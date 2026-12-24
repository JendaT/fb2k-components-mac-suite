//
//  TidalPlaylistSync.mm
//  foo_jl_tidal_mac
//
//  Bidirectional playlist sync between Tidal and foobar2000
//

#import "TidalPlaylistSync.h"
#import "TidalErrors.h"
#include <atomic>
#include <memory>
#import "../Services/TidalStreamResolver.h"
#import "TidalConfig.h"
#import "TidalModels.h"
#import "SyncPlanner.h"
#import "SyncMap.h"
#import "FolderTreeWalker.h"
#import "URLUtils.h"
#import "DownloadLink.h"
#import "../API/TidalAPI.h"
#import "../Integration/TidalPlaylistLock.h"
#include "../fb2k_sdk.h"

// JLTidalSyncChange / JLTidalSyncReport implementations live in
// SyncPlanner.mm so the pure planner and its tests link without this
// SDK-coupled orchestration file.

#pragma mark - Downloaded files

/// The TIDAL_TRACK_ID tag of a non-TIDAL entry (a file the saver
/// downloaded), or nil. Info that is not loaded counts as no tag.
static NSString *downloadedTrackTag(const metadb_handle_ptr &handle) {
    metadb_info_container::ptr info;
    if (!handle->get_info_ref(info)) return nil;
    const char *value = info->info().meta_get("TIDAL_TRACK_ID", 0);
    if (!value || !*value) return nil;
    return [NSString stringWithUTF8String:value];
}

/// The TIDAL track an entry stands for: the id of a tidal:// track, else
/// the TIDAL_TRACK_ID tag of a downloaded file. nil for anything else.
static NSString *entryTrackID(const metadb_handle_ptr &handle) {
    NSString *path = [NSString stringWithUTF8String:handle->get_path()];
    NSString *tag = tidal::isTidalURL(handle->get_path()) ? nil : downloadedTrackTag(handle);
    return [JLTidalDownloadLink trackIDForPath:path tagValue:tag];
}

/// Downloaded files in a synced playlist, captured before Update or Move
/// clears it, so the re-added TIDAL tracks can be swapped back to them.
struct LocalRows {
    metadb_handle_list handles;
    NSArray<NSString *> *trackIDs = @[];  // one per handle
};

/// Main thread. The playlist's non-TIDAL rows that carry a TIDAL track id,
/// in playlist order.
static LocalRows collectDownloadedRows(t_size playlistIdx) {
    LocalRows rows;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(playlistIdx);
    for (t_size i = 0; i < count; i++) {
        @autoreleasepool {
            metadb_handle_ptr handle = pm->playlist_get_item_handle(playlistIdx, i);
            if (handle.is_empty() || tidal::isTidalURL(handle->get_path())) continue;
            NSString *trackID = [JLTidalDownloadLink trackIDForPath:nil tagValue:downloadedTrackTag(handle)];
            if (!trackID) continue;
            rows.handles.add_item(handle);
            [ids addObject:trackID];
        }
    }
    rows.trackIDs = [ids copy];
    return rows;
}

#pragma mark - Playlist identity

/// Playlist identity that survives the wait for an async import.
///
/// process_locations_async returns immediately, and applyPull goes on to
/// delete playlists in the same loop -- every removal shifts the indices
/// above it. A captured index therefore names a different playlist by the
/// time the import lands: tracks were dropped by the bounds check, or worse,
/// appended to whichever playlist had slid into that slot. A GUID names the
/// same playlist or nothing at all.
static GUID capturePlaylistGUID(t_size playlistIdx) {
    playlist_manager_v5::ptr pm5;
    if (playlist_manager_v5::tryGet(pm5)) {
        return pm5->playlist_get_guid(playlistIdx);
    }
    return pfc::guid_null;  // pre-2.0 host: fall back to the index
}

/// Re-resolve at completion time. Returns SIZE_MAX when the playlist is gone,
/// which the caller must treat as "drop these tracks", not "use index 0".
static t_size resolvePlaylistIndex(const GUID &guid, t_size fallbackIdx) {
    playlist_manager_v5::ptr pm5;
    if (playlist_manager_v5::tryGet(pm5) && guid != pfc::guid_null) {
        return pm5->find_playlist_by_guid(guid);
    }
    return fallbackIdx;
}

/// Main thread. The playlist's GUID as the sync map stores it; nil on a host
/// without playlist GUIDs.
static NSString *playlistGUIDString(t_size playlistIdx) {
    pfc::string8 text = pfc::print_guid(capturePlaylistGUID(playlistIdx));
    return [JLTidalSyncMap playlistGUIDFromValue:[NSString stringWithUTF8String:text.c_str()]];
}

static NSString *playlistName(t_size playlistIdx) {
    pfc::string8 name;
    playlist_manager::get()->playlist_get_name(playlistIdx, name);
    return [NSString stringWithUTF8String:name.c_str()] ?: @"";
}

/// Main thread. The first playlist with exactly this name, other than
/// `except`; SIZE_MAX when there is none. playlist_manager::find_playlist
/// ignores case, which could answer with a playlist the plan didn't mean.
static t_size findPlaylistNamed(NSString *name, t_size except = SIZE_MAX) {
    const t_size count = playlist_manager::get()->get_playlist_count();
    for (t_size i = 0; i < count; i++) {
        if (i != except && [playlistName(i) isEqualToString:name]) return i;
    }
    return SIZE_MAX;
}

/// Main thread. The local playlist a change or map entry means: the one with
/// the GUID or none, and only without a GUID the one with the name.
static t_size findPlaylist(NSString *guid, NSString *name) {
    if (!guid) return findPlaylistNamed(name);
    const GUID parsed = pfc::GUID_from_text([guid UTF8String]);
    if (parsed == pfc::guid_null) return SIZE_MAX;
    const t_size idx = resolvePlaylistIndex(parsed, SIZE_MAX);
    return idx < playlist_manager::get()->get_playlist_count() ? idx : SIZE_MAX;
}

/// Main thread. Every playlist, without track IDs.
static NSArray<JLTidalLocalPlaylist *> *readLocalPlaylists() {
    auto pm = playlist_manager::get();
    const t_size count = pm->get_playlist_count();
    NSMutableArray<JLTidalLocalPlaylist *> *playlists = [NSMutableArray arrayWithCapacity:count];
    for (t_size i = 0; i < count; i++) {
        [playlists addObject:[[JLTidalLocalPlaylist alloc]
            initWithIndex:i
             playlistGUID:playlistGUIDString(i)
                     name:playlistName(i)
                itemCount:(NSInteger)pm->playlist_get_item_count(i)]];
    }
    return [playlists copy];
}

#pragma mark - JLTidalPlaylistSync

static NSString * const kSyncMapKey = @"foo_tidal.sync_map";

@interface JLTidalPlaylistSync ()
// syncMap is confined to stateQueue: every mutation and saveMappings runs
// there so concurrent completion handlers cannot corrupt the map or race the
// save.
@property (nonatomic, strong) JLTidalSyncMap *syncMap;
@property (nonatomic, strong) dispatch_queue_t stateQueue;

// Cached data from preview (used during apply)
@property (nonatomic, strong) NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *cachedPlaylistTracks;
@end

@implementation JLTidalPlaylistSync

+ (instancetype)shared {
    static JLTidalPlaylistSync *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[JLTidalPlaylistSync alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _syncMap = [[JLTidalSyncMap alloc] init];
        _stateQueue = dispatch_queue_create("com.foobar2000.tidal.sync.state", DISPATCH_QUEUE_SERIAL);
        _cachedPlaylistTracks = @{};
        [self loadMappings];
    }
    return self;
}

#pragma mark - Naming

- (NSString *)foobarNameForPlaylist:(JLTidalPlaylist *)playlist
                         folderPath:(NSString *)folderPath {
    return [JLTidalSyncPlanner foobarNameForTitle:playlist.title folderPath:folderPath];
}

- (NSString *)tidalTitleFromFoobarName:(NSString *)foobarName {
    return [JLTidalSyncPlanner tidalTitleFromFoobarName:foobarName];
}

- (BOOL)isTidalSyncedName:(NSString *)foobarName {
    return [JLTidalSyncPlanner isTidalSyncedName:foobarName];
}

#pragma mark - Pull from Tidal (Preview)

- (void)previewPullFromTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion {
    tidal::logInfo("PlaylistSync: previewing pull from Tidal");

    dispatch_group_t group = dispatch_group_create();
    __block NSArray<JLTidalPlaylist *> *playlists = nil;
    __block NSArray<JLTidalPlaylistFolder *> *folders = nil;
    __block NSArray<JLTidalTrack *> *favTracks = nil;
    __block NSArray<JLTidalAlbum *> *favAlbums = nil;
    __block NSError *playlistsError = nil;
    __block NSError *foldersError = nil;
    __block NSError *favTracksError = nil;
    __block NSError *favAlbumsError = nil;

    // Fetch playlists (paginated inside the API - full list or error)
    dispatch_group_enter(group);
    [[JLTidalAPI shared] getUserPlaylistsWithCompletion:^(NSArray<JLTidalPlaylist *> *result, NSError *error) {
        playlistsError = error;
        playlists = result ?: @[];
        dispatch_group_leave(group);
    }];

    // Fetch the folder tree (v2). NOT an acceptable fallback to treat as
    // empty: local names embed the folder path, so an empty or cut-off tree
    // moves every foldered playlist back to a flat "TIDAL > X" -- exactly the
    // "a failed fetch is never an empty collection" rule stated three lines
    // below for favourites. The walker fails the whole fetch on any
    // incomplete listing.
    dispatch_group_enter(group);
    [[JLTidalAPI shared] getPlaylistFolderTreeWithCompletion:^(JLTidalFolderTree *tree, NSError *error) {
        if (error) {
            tidal::logError([[NSString stringWithFormat:@"PlaylistSync: folder fetch failed: %@",
                              error.localizedDescription] UTF8String]);
            foldersError = error;
        }
        folders = tree.folders ?: @[];
        dispatch_group_leave(group);
    }];

    // Fetch all favorite tracks. A failed fetch is recorded, never treated
    // as an empty collection - that would destroy the local playlist.
    dispatch_group_enter(group);
    [[JLTidalAPI shared] getAllFavoriteTracksWithCompletion:^(NSArray<JLTidalTrack *> *result, NSError *error) {
        favTracksError = error;
        favTracks = result ?: @[];
        dispatch_group_leave(group);
    }];

    // Fetch all favorite albums (same failure semantics)
    dispatch_group_enter(group);
    [[JLTidalAPI shared] getAllFavoriteAlbumsWithCompletion:^(NSArray<JLTidalAlbum *> *result, NSError *error) {
        favAlbumsError = error;
        favAlbums = result ?: @[];
        dispatch_group_leave(group);
    }];

    dispatch_group_notify(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (playlistsError) {
            // Without the authoritative playlist list nothing can be planned
            // safely - in particular no deletes may be proposed.
            completion(nil, playlistsError);
            return;
        }
        if (foldersError) {
            // Same reasoning: local names embed the folder path, so planning
            // against an unverified folder tree proposes a rename (Create +
            // Delete) for every foldered playlist.
            completion(nil, foldersError);
            return;
        }

        // Build folder path mapping and UUID -> folder path mapping
        NSDictionary<NSString *, NSString *> *folderPaths =
            [JLTidalSyncPlanner folderPathsForFolders:folders];
        NSDictionary<NSString *, NSString *> *playlistFolderPaths =
            [JLTidalSyncPlanner playlistFolderPathsForFolders:folders folderPaths:folderPaths];

        // Fetch tracks for each playlist with bounded concurrency. Failures
        // are recorded per playlist and exclude it from planning - a fetch
        // failure must never look like an empty remote playlist.
        dispatch_group_t tracksGroup = dispatch_group_create();
        NSMutableDictionary<NSString *, NSArray<JLTidalTrack *> *> *allTracks = [NSMutableDictionary dictionary];
        NSMutableSet<NSString *> *failedUUIDs = [NSMutableSet set];
        __block NSError *firstTrackError = nil;
        dispatch_queue_t writeQueue = dispatch_queue_create("com.foobar2000.tidal.sync.trackwrite", DISPATCH_QUEUE_SERIAL);
        // Completions run on the URL session's queue, so signaling there
        // cannot deadlock this loop (which runs on a global queue thread).
        dispatch_semaphore_t fetchSlots = dispatch_semaphore_create(4);

        for (JLTidalPlaylist *playlist in playlists) {
            dispatch_semaphore_wait(fetchSlots, DISPATCH_TIME_FOREVER);
            dispatch_group_enter(tracksGroup);
            [[JLTidalAPI shared] getAllPlaylistTracksForPlaylistID:playlist.playlistUUID
                                                        completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
                dispatch_sync(writeQueue, ^{
                    if (error) {
                        [failedUUIDs addObject:playlist.playlistUUID];
                        if (!firstTrackError) firstTrackError = error;
                    } else {
                        allTracks[playlist.playlistUUID] = tracks ?: @[];
                    }
                });
                dispatch_semaphore_signal(fetchSlots);
                dispatch_group_leave(tracksGroup);
            }];
        }

        dispatch_group_notify(tracksGroup, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self finishPullPreviewWithPlaylists:playlists
                             playlistFolderPaths:playlistFolderPaths
                                       allTracks:[allTracks copy]
                                     failedUUIDs:[failedUUIDs copy]
                                 firstTrackError:firstTrackError
                                       favTracks:favTracks
                                  favTracksError:favTracksError
                                       favAlbums:favAlbums
                                  favAlbumsError:favAlbumsError
                                      completion:completion];
        });
    });
}

// Phase 2 of the pull preview: snapshot fb2k playlist state on the main
// thread (playlist_manager is main-thread-only per fb2k SDK), then plan
// off-main on the snapshots.
- (void)finishPullPreviewWithPlaylists:(NSArray<JLTidalPlaylist *> *)playlists
                   playlistFolderPaths:(NSDictionary<NSString *, NSString *> *)playlistFolderPaths
                             allTracks:(NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *)allTracks
                           failedUUIDs:(NSSet<NSString *> *)failedUUIDs
                       firstTrackError:(NSError *)firstTrackError
                             favTracks:(NSArray<JLTidalTrack *> *)favTracks
                        favTracksError:(NSError *)favTracksError
                             favAlbums:(NSArray<JLTidalAlbum *> *)favAlbums
                        favAlbumsError:(NSError *)favAlbumsError
                            completion:(JLTidalSyncPreviewCompletion)completion {
    // If every track/favorites fetch failed, the preview has nothing
    // trustworthy to plan with - fail it instead of proposing changes.
    NSUInteger attempted = playlists.count + 2;
    NSUInteger failed = failedUUIDs.count + (favTracksError ? 1 : 0) + (favAlbumsError ? 1 : 0);
    if (attempted > 0 && failed == attempted) {
        NSError *err = firstTrackError ?: favTracksError ?: favAlbumsError;
        tidal::logError([[NSString stringWithFormat:@"PlaylistSync: preview aborted, all %lu fetches failed: %@",
                          (unsigned long)failed, err.localizedDescription] UTF8String]);
        completion(nil, err);
        return;
    }

    // Names are pure derivations - compute before the main-thread hop.
    NSMutableDictionary<NSString *, NSString *> *nameByUUID = [NSMutableDictionary dictionary];
    for (JLTidalPlaylist *playlist in playlists) {
        NSString *folderPath = playlistFolderPaths[playlist.playlistUUID];
        nameByUUID[playlist.playlistUUID] = [self foobarNameForPlaylist:playlist folderPath:folderPath];
    }

    fb2k::inMainThread([self, playlists, allTracks, failedUUIDs,
                        favTracks, favTracksError, favAlbums, favAlbumsError,
                        nameByUUID, completion]() {
        NSArray<JLTidalLocalPlaylist *> *localPlaylists = readLocalPlaylists();
        JLTidalSyncMap *map = [self syncMapAdoptingPlaylistGUIDsFrom:localPlaylists];

        JLTidalPullSnapshot *snapshot = [[JLTidalPullSnapshot alloc] init];
        snapshot.playlists = playlists;
        snapshot.nameByUUID = nameByUUID;
        snapshot.tracksByUUID = allTracks;
        snapshot.failedUUIDs = failedUUIDs;
        snapshot.favoriteTracks = favTracks ?: @[];
        snapshot.favoriteTracksFailed = favTracksError != nil;
        snapshot.favoriteAlbums = favAlbums ?: @[];
        snapshot.favoriteAlbumsFailed = favAlbumsError != nil;
        snapshot.localPlaylists = localPlaylists;
        snapshot.nameToUUID = map.nameToUUID;
        snapshot.uuidToName = map.uuidToName;
        snapshot.uuidToGUID = map.uuidToGUID;

        for (JLTidalLocalPlaylist *local in [JLTidalSyncPlanner localPlaylistsToDiffForSnapshot:snapshot]) {
            local.trackIDs = [self trackIDSetFromPlaylist:local.index count:(t_size)local.itemCount];
        }

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [self planPullPreviewWithSnapshot:snapshot completion:completion];
        });
    });
}

// Phase 3 of the pull preview: pure planning on snapshots, off-main.
- (void)planPullPreviewWithSnapshot:(JLTidalPullSnapshot *)snapshot
                         completion:(JLTidalSyncPreviewCompletion)completion {
    NSArray<JLTidalSyncChange *> *changes = [JLTidalSyncPlanner pullChangesForSnapshot:snapshot];

    // Cache for apply phase (successful fetches only - apply can never
    // touch a playlist whose remote state is unknown)
    NSMutableDictionary *cached = [snapshot.tracksByUUID mutableCopy];
    if (!snapshot.favoriteTracksFailed) {
        cached[[JLTidalSyncPlanner favoriteTracksKey]] = snapshot.favoriteTracks;
    }
    self.cachedPlaylistTracks = [cached copy];

    NSUInteger excluded = snapshot.failedUUIDs.count +
        (snapshot.favoriteTracksFailed ? 1 : 0) + (snapshot.favoriteAlbumsFailed ? 1 : 0);
    if (excluded > 0) {
        tidal::logError([[NSString stringWithFormat:
            @"PlaylistSync: preview excluded %lu collection(s) whose fetch failed; "
            @"they will not be modified or deleted",
            (unsigned long)excluded] UTF8String]);
    }

    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:changes];
    tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: preview complete - %@",
                     [report summary]] UTF8String]);
    completion(report, nil);
}

#pragma mark - Pull from Tidal (Apply)

- (void)applyPullWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL, NSError *))completion {
    tidal::logInfo("PlaylistSync: applying pull from Tidal");

    // Imports are asynchronous; the group keeps the completion honest by
    // holding it until every one of them has landed. The counter turns a
    // silent partial failure into a reported one.
    dispatch_group_t importGroup = dispatch_group_create();
    auto failureCount = std::make_shared<std::atomic<int>>(0);

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        fb2k::inMainThread([self, report, completion, importGroup, failureCount]() {
            auto pm = playlist_manager::get();

            for (JLTidalSyncChange *change in report.changes) {
                switch (change.changeType) {
                    case JLTidalSyncChangeTypeCreate: {
                        pfc::string8 name([change.playlistName UTF8String]);
                        t_size newIdx = pm->create_playlist(name, name.length(), SIZE_MAX);

                        if (newIdx != SIZE_MAX) {
                            NSArray<JLTidalTrack *> *tracks = self.cachedPlaylistTracks[change.tidalUUID];
                            if (tracks.count > 0) {
                                [self addTracks:tracks toPlaylistIndex:newIdx
                                    importGroup:importGroup failureCount:failureCount.get()];
                            }
                            // Install sync lock
                            tidal::installSyncLock(newIdx);
                            [self recordName:change.playlistName
                                playlistGUID:playlistGUIDString(newIdx)
                                     forUUID:change.tidalUUID];
                        }
                        break;
                    }

                    case JLTidalSyncChangeTypeUpdate: {
                        t_size idx = findPlaylist(change.playlistGUID, change.playlistName);
                        if (idx != SIZE_MAX) {
                            // Clear and re-add all tracks (simple full sync).
                            // Downloaded files go back in place of theirs.
                            LocalRows downloaded = collectDownloadedRows(idx);
                            pm->playlist_clear(idx);
                            NSArray<JLTidalTrack *> *tracks = self.cachedPlaylistTracks[change.tidalUUID];
                            if (tracks.count > 0) {
                                [self addTracks:tracks toPlaylistIndex:idx
                                    importGroup:importGroup failureCount:failureCount.get()
                                   keepingLocal:&downloaded];
                            }
                        }
                        break;
                    }

                    case JLTidalSyncChangeTypeDelete: {
                        t_size idx = findPlaylist(change.playlistGUID, change.playlistName);
                        BOOL removed = NO;
                        if (idx != SIZE_MAX && ![playlistName(idx) isEqualToString:change.playlistName]) {
                            // Renamed since the preview, so it is the user's
                            // now. The next pull unlinks it.
                            tidal::logInfo([[NSString stringWithFormat:
                                @"\"%@\" was renamed since the preview; not removed",
                                change.playlistName] UTF8String]);
                            break;
                        }
                        if (idx != SIZE_MAX) {
                            // Our own lock blocks playlist removal, so this
                            // call quietly failed while the mapping was dropped
                            // anyway -- the Delete was then re-proposed on every
                            // later pull, and push saw an unmapped playlist and
                            // created a remote duplicate.
                            tidal::removeSyncLock(idx);
                            removed = pm->remove_playlist(idx);
                            if (!removed) {
                                tidal::logError([[NSString stringWithFormat:
                                    @"Could not remove playlist \"%@\"; keeping its mapping",
                                    change.playlistName] UTF8String]);
                            }
                        } else {
                            removed = YES;  // already gone locally
                        }

                        // Drop the mapping only when the playlist is really gone.
                        if (removed) [self removeMappingForUUID:change.tidalUUID];
                        break;
                    }

                    case JLTidalSyncChangeTypeUnlink:
                        [self removeMappingForUUID:change.tidalUUID];
                        tidal::logInfo([[NSString stringWithFormat:
                            @"\"%@\" is gone from TIDAL; the playlist you renamed stays and is no longer synced",
                            change.playlistName] UTF8String]);
                        break;

                    case JLTidalSyncChangeTypeRename:
                        [self applyMove:change importGroup:importGroup failureCount:failureCount.get()];
                        break;

                    case JLTidalSyncChangeTypeUnchanged:
                        break;
                }
            }

            // Handle favorite albums that need track fetching, then wait for
            // every queued import before telling the caller we are done.
            [self fetchAndApplyFavoriteAlbums:report
                                  importGroup:importGroup
                                 failureCount:failureCount.get()
                                   completion:^(BOOL ok, NSError *error) {
                dispatch_group_notify(importGroup,
                                      dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    int failures = failureCount->load();
                    if (failures > 0) {
                        tidal::logError([[NSString stringWithFormat:
                            @"PlaylistSync: pull finished with %d failed import(s) or move(s)", failures] UTF8String]);
                        completion(NO, error ?: JLTidalError(JLTidalErrorInternal,
                            [NSString stringWithFormat:@"%d playlist import(s) or move(s) failed", failures]));
                        return;
                    }
                    completion(ok, error);
                });
            }];
        });
    });
}

#pragma mark - Push to Tidal (Preview)

- (void)previewPushToTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion {
    tidal::logInfo("PlaylistSync: previewing push to Tidal");

    // First, get current Tidal state (paginated - full list or error)
    [[JLTidalAPI shared] getUserPlaylistsWithCompletion:^(NSArray<JLTidalPlaylist *> *tidalPlaylists, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        // Snapshot the fb2k playlists on the main thread
        // (playlist_manager is main-thread-only per fb2k SDK), then plan
        // off-main on the snapshot.
        fb2k::inMainThread([self, tidalPlaylists, completion]() {
            NSArray<JLTidalLocalPlaylist *> *localPlaylists = readLocalPlaylists();
            JLTidalSyncMap *map = [self syncMapAdoptingPlaylistGUIDsFrom:localPlaylists];

            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSSet<NSString *> *tidalUUIDs = [NSSet setWithArray:[tidalPlaylists valueForKey:@"playlistUUID"]];
                NSArray<JLTidalSyncChange *> *changes =
                    [JLTidalSyncPlanner pushChangesForLocalPlaylists:localPlaylists
                                                          uuidToName:map.uuidToName
                                                          nameToUUID:map.nameToUUID
                                                          uuidToGUID:map.uuidToGUID
                                                     knownTidalUUIDs:tidalUUIDs];

                JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:changes];
                tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: push preview - %@",
                                 [report summary]] UTF8String]);
                completion(report, nil);
            });
        });
    }];
}

#pragma mark - Push to Tidal (Apply)

- (void)applyPushWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL, NSError *))completion {
    tidal::logInfo("PlaylistSync: applying push to Tidal");

    dispatch_group_t group = dispatch_group_create();
    // firstError and the sync map are only touched on stateQueue -
    // completion handlers arrive concurrently from the URL session.
    __block NSError *firstError = nil;

    for (JLTidalSyncChange *change in report.changes) {
        if (change.changeType == JLTidalSyncChangeTypeCreate) {
            dispatch_group_enter(group);
            NSString *title = [self tidalTitleFromFoobarName:change.playlistName];

            [[JLTidalAPI shared] createPlaylistWithTitle:title
                                            description:nil
                                             completion:^(JLTidalPlaylist *playlist, NSError *error) {
                if (error) {
                    dispatch_sync(self.stateQueue, ^{
                        if (!firstError) firstError = error;
                    });
                    dispatch_group_leave(group);
                    return;
                }

                // Record the mapping as soon as the remote playlist exists.
                // Deferring it until after the tracks were added meant that any
                // failure in between -- most realistically a 429 on the ETag
                // probe -- left an empty playlist on the TIDAL account with no
                // local mapping, so the next push created another one.
                [self recordName:change.playlistName
                    playlistGUID:change.playlistGUID
                         forUUID:playlist.playlistUUID];

                // Add tracks from foobar playlist (with ISRC resolution)
                [self resolveTidalTrackIDsForChange:change
                                         completion:^(NSArray<NSString *> *trackIDs) {
                    if (trackIDs.count > 0 && playlist.playlistUUID) {
                        // Get ETag first
                        [[JLTidalAPI shared] getPlaylistETagForID:playlist.playlistUUID
                                                      completion:^(NSString *etag, NSError *etagError) {
                            if (etag) {
                                [[JLTidalAPI shared] addTrackIDs:trackIDs
                                                   toPlaylistID:playlist.playlistUUID
                                                           etag:etag
                                                     completion:^(BOOL success, NSError *addError) {
                                    dispatch_sync(self.stateQueue, ^{
                                        if (addError && !firstError) firstError = addError;
                                    });
                                    // Mappings are persisted once, after the group completes
                                    dispatch_group_leave(group);
                                }];
                            } else {
                                // The playlist was created but its tracks were
                                // not added. Reporting success here is what made
                                // "Push complete" appear over an empty remote
                                // playlist.
                                tidal::logError([[NSString stringWithFormat:
                                    @"Push: created \"%@\" but could not read its ETag: %@",
                                    change.playlistName,
                                    etagError.localizedDescription ?: @"no ETag in response"] UTF8String]);
                                dispatch_sync(self.stateQueue, ^{
                                    if (!firstError) {
                                        firstError = etagError ?: JLTidalError(JLTidalErrorInvalidResponse,
                                            @"Playlist created but its ETag could not be read");
                                    }
                                });
                                dispatch_group_leave(group);
                            }
                        }];
                    } else {
                        dispatch_group_leave(group);
                    }
                }];
            }];
        } else if (change.changeType == JLTidalSyncChangeTypeUpdate && change.tidalUUID) {
            dispatch_group_enter(group);
            // For update, we need to get current Tidal tracks, diff, and apply
            [self pushTrackChangesForChange:change
                                 completion:^(NSError *error) {
                if (error) {
                    dispatch_sync(self.stateQueue, ^{
                        if (!firstError) firstError = error;
                    });
                }
                dispatch_group_leave(group);
            }];
        }
    }

    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        __block NSError *pushError = nil;
        dispatch_sync(self.stateQueue, ^{
            pushError = firstError;
        });
        if (pushError) {
            tidal::logError([[NSString stringWithFormat:@"PlaylistSync: push failed: %@",
                              pushError.localizedDescription] UTF8String]);
            completion(NO, pushError);
        } else {
            dispatch_async(self.stateQueue, ^{
                [self saveMappings];
            });
            tidal::logInfo("PlaylistSync: push complete");
            completion(YES, nil);
        }
    });
}

#pragma mark - Helpers

/// Apply one Move: rename the old local playlist in place, so it keeps its
/// tracks, order, position and GUID. Main thread only. A failure is logged
/// and counted, and the old mapping is kept so the next pull plans it again.
- (void)applyMove:(JLTidalSyncChange *)change
      importGroup:(dispatch_group_t)importGroup
     failureCount:(std::atomic<int> *)failureCount {
    auto pm = playlist_manager::get();
    NSString *oldName = change.previousName;
    NSString *newName = change.playlistName;
    pfc::string8 newStr([newName UTF8String]);

    t_size idx = findPlaylist(change.playlistGUID, oldName);
    if (idx == SIZE_MAX) {
        tidal::logError([[NSString stringWithFormat:
            @"Move: \"%@\" no longer exists; keeping its mapping", oldName] UTF8String]);
        if (failureCount) failureCount->fetch_add(1);
        return;
    }
    // Renamed since the preview: the user's name wins.
    if (![playlistName(idx) isEqualToString:oldName]) {
        tidal::logError([[NSString stringWithFormat:
            @"Move: \"%@\" was renamed since the preview; left as it is", oldName] UTF8String]);
        if (failureCount) failureCount->fetch_add(1);
        return;
    }
    // Created since the preview: renaming would leave two playlists with
    // the same name.
    if (findPlaylistNamed(newName, idx) != SIZE_MAX) {
        tidal::logError([[NSString stringWithFormat:
            @"Move: \"%@\" already exists; \"%@\" left as it is", newName, oldName] UTF8String]);
        if (failureCount) failureCount->fetch_add(1);
        return;
    }

    // Our own lock blocks rename (filter_rename). Lift it for the rename
    // only, and put it back whether or not the rename went through.
    bool hadLock = tidal::removeSyncLock(idx);
    bool renamed = pm->playlist_rename(idx, newStr.get_ptr(), newStr.length());
    if (hadLock) tidal::installSyncLock(idx);
    if (!renamed) {
        tidal::logError([[NSString stringWithFormat:
            @"Move: could not rename \"%@\" to \"%@\"; keeping its mapping", oldName, newName] UTF8String]);
        if (failureCount) failureCount->fetch_add(1);
        return;
    }

    // Tracks differ: full re-sync, as Update does. Identical tracks: done.
    if (change.tracksAdded > 0 || change.tracksRemoved > 0) {
        LocalRows downloaded = collectDownloadedRows(idx);
        pm->playlist_clear(idx);
        NSArray<JLTidalTrack *> *tracks = self.cachedPlaylistTracks[change.tidalUUID];
        if (tracks.count > 0) {
            [self addTracks:tracks toPlaylistIndex:idx
                importGroup:importGroup failureCount:failureCount
               keepingLocal:&downloaded];
        }
    }

    [self recordName:newName playlistGUID:playlistGUIDString(idx) forUUID:change.tidalUUID];
    tidal::logInfo([[NSString stringWithFormat:@"Move: \"%@\" -> \"%@\"%@", oldName, newName,
                     (change.tracksAdded > 0 || change.tracksRemoved > 0) ? @" (tracks re-synced)" : @""] UTF8String]);
}

/// Notify class for async track import during sync.
///
/// Imports are network-bound and land long after applyPull's loop returns, so
/// the caller has to be able to wait for them: reporting "Pull complete" over
/// still-empty playlists let a second preview taken inside that window snapshot
/// them as empty, plan an Update, and double every track when both imports
/// landed. The group is left exactly once, on either outcome.
class TidalSyncImportNotify : public process_locations_notify {
public:
    GUID m_playlistGUID;
    t_size m_playlistIndex;  // fallback only, for hosts without playlist_manager_v5
    pfc::string_list_impl m_paths;
    dispatch_group_t m_group;
    std::atomic<int> *m_failureCount;
    LocalRows m_localRows;  // downloaded files that take their track's place

    TidalSyncImportNotify(GUID playlistGUID, t_size playlistIndex,
                          dispatch_group_t group, std::atomic<int> *failureCount)
        : m_playlistGUID(playlistGUID), m_playlistIndex(playlistIndex),
          m_group(group), m_failureCount(failureCount) {}

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() > 0) {
            auto pm = playlist_manager::get();
            t_size idx = resolvePlaylistIndex(m_playlistGUID, m_playlistIndex);
            if (idx < pm->get_playlist_count()) {
                pm->playlist_undo_backup(idx);
                pfc::bit_array_false noSelect;
                if (m_localRows.trackIDs.count > 0) {
                    metadb_handle_list merged = keepDownloadedFiles(items);
                    pm->playlist_insert_items(idx, SIZE_MAX, merged, noSelect);
                } else {
                    pm->playlist_insert_items(idx, SIZE_MAX, items, noSelect);
                }
            } else {
                tidal::logError("Sync import: target playlist no longer exists, tracks dropped");
                if (m_failureCount) m_failureCount->fetch_add(1);
            }
        } else if (m_paths.get_count() > 0) {
            tidal::logError("Sync import: no items resolved from the requested locations");
            if (m_failureCount) m_failureCount->fetch_add(1);
        }
        finish();
    }

    void on_aborted() override {
        tidal::logError("Sync import aborted");
        if (m_failureCount) m_failureCount->fetch_add(1);
        finish();
    }

private:
    std::atomic<bool> m_finished{false};

    // TIDAL's order, with each downloaded file in place of its track.
    metadb_handle_list keepDownloadedFiles(metadb_handle_list_cref items) {
        NSMutableArray<NSString *> *importedIDs = [NSMutableArray arrayWithCapacity:items.get_count()];
        for (t_size i = 0; i < items.get_count(); i++) {
            NSString *trackID = [JLTidalDownloadLink trackIDForPath:
                                 [NSString stringWithUTF8String:items[i]->get_path()] tagValue:nil];
            [importedIDs addObject:trackID ?: @""];
        }
        NSArray<NSNumber *> *subst =
            [JLTidalDownloadLink substitutionIndicesForImportedIDs:importedIDs localIDs:m_localRows.trackIDs];
        metadb_handle_list merged;
        size_t kept = 0;
        for (t_size i = 0; i < items.get_count(); i++) {
            NSUInteger k = i < subst.count ? subst[i].unsignedIntegerValue : NSNotFound;
            if (k != NSNotFound && k < m_localRows.handles.get_count()) {
                merged.add_item(m_localRows.handles[k]);
                kept++;
            } else {
                merged.add_item(items[i]);
            }
        }
        if (kept > 0) {
            tidal::logInfo([[NSString stringWithFormat:@"Sync import: kept %zu downloaded file(s) in place of their TIDAL entries",
                             kept] UTF8String]);
        }
        return merged;
    }

    void finish() {
        if (m_group && !m_finished.exchange(true)) dispatch_group_leave(m_group);
    }
};

- (void)addTracks:(NSArray<JLTidalTrack *> *)tracks
  toPlaylistIndex:(t_size)playlistIdx
     importGroup:(dispatch_group_t)importGroup
    failureCount:(std::atomic<int> *)failureCount {
    [self addTracks:tracks toPlaylistIndex:playlistIdx importGroup:importGroup
       failureCount:failureCount keepingLocal:nullptr];
}

/// `localRows`: downloaded files that replace their track as it is added
/// (Update and Move); nullptr for none.
- (void)addTracks:(NSArray<JLTidalTrack *> *)tracks
  toPlaylistIndex:(t_size)playlistIdx
     importGroup:(dispatch_group_t)importGroup
    failureCount:(std::atomic<int> *)failureCount
    keepingLocal:(const LocalRows *)localRows {
    if (tracks.count == 0) return;

    // fb2k opens an info reader per imported location. Without this, a pull of
    // N tracks issues N authenticated GETs from the loader thread for metadata
    // we already hold fully parsed.
    [[JLTidalStreamResolver shared] seedMetadataForTracks:tracks];

    if (importGroup) dispatch_group_enter(importGroup);
    auto notify = new service_impl_t<TidalSyncImportNotify>(
        capturePlaylistGUID(playlistIdx), playlistIdx, importGroup, failureCount);
    if (localRows) notify->m_localRows = *localRows;
    for (JLTidalTrack *track in tracks) {
        NSString *url = [NSString stringWithFormat:@"tidal://track/%@", track.trackID];
        notify->m_paths.add_item([url UTF8String]);
    }

    pfc::list_t<const char*> pathPtrs;
    for (t_size i = 0; i < notify->m_paths.get_count(); i++) {
        pathPtrs.add_item(notify->m_paths[i]);
    }

    playlist_incoming_item_filter_v2::get()->process_locations_async(
        pathPtrs,
        playlist_incoming_item_filter_v2::op_flag_no_filter |
        playlist_incoming_item_filter_v2::op_flag_delay_ui,
        nullptr, nullptr, nullptr,
        notify
    );
}

/// Main thread. Give the map entries without a GUID that of the playlist with
/// their name, and return a copy of the map to plan with. This changes the map
/// in memory only; the next applied Pull or Push writes it.
- (JLTidalSyncMap *)syncMapAdoptingPlaylistGUIDsFrom:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists {
    __block JLTidalSyncMap *copy = nil;
    dispatch_sync(self.stateQueue, ^{
        [self.syncMap adoptPlaylistGUIDs:
            [JLTidalSyncPlanner playlistGUIDsToAdoptFrom:localPlaylists
                                              uuidToName:self.syncMap.uuidToName
                                              nameToUUID:self.syncMap.nameToUUID
                                              uuidToGUID:self.syncMap.uuidToGUID]];
        copy = [self.syncMap copy];
    });
    return copy;
}

- (void)recordName:(NSString *)name playlistGUID:(NSString *)guid forUUID:(NSString *)uuid {
    if (!uuid) return;
    dispatch_sync(self.stateQueue, ^{
        [self.syncMap setName:name playlistGUID:guid forUUID:uuid];
    });
}

- (void)removeMappingForUUID:(NSString *)uuid {
    if (!uuid) return;
    dispatch_sync(self.stateQueue, ^{
        [self.syncMap removeUUID:uuid];
    });
}

- (NSString *)mappedPlaylistGUIDForUUID:(NSString *)uuid {
    __block NSString *guid = nil;
    dispatch_sync(self.stateQueue, ^{
        guid = self.syncMap.uuidToGUID[uuid];
    });
    return guid;
}

// Main-thread-only: reads playlist items via playlist_manager.
- (NSSet<NSString *> *)trackIDSetFromPlaylist:(t_size)playlistIdx count:(t_size)count {
    NSMutableSet *set = [NSMutableSet setWithCapacity:count];
    auto pm = playlist_manager::get();

    for (t_size i = 0; i < count; i++) {
        @autoreleasepool {
            metadb_handle_ptr handle = pm->playlist_get_item_handle(playlistIdx, i);
            if (handle.is_valid()) {
                // A downloaded file with its TIDAL_TRACK_ID tag counts as
                // that track, so a playlist whose entries were swapped to
                // the saved files is not flagged for Update.
                NSString *trackID = entryTrackID(handle);
                if (trackID) [set addObject:trackID];
            }
        }
    }
    return set;
}

/// Resolve track IDs with ISRC fallback for non-tidal tracks.
/// Collects tidal:// track IDs directly, then looks up ISRC for local files.
/// Playlist reads happen on the main thread (playlist_manager is
/// main-thread-only per fb2k SDK); ISRC lookups run off-main with bounded
/// concurrency, deduplicated so each ISRC is looked up once.
- (void)resolveTidalTrackIDsForChange:(JLTidalSyncChange *)change
                           completion:(void (^)(NSArray<NSString *> *trackIDs))completion {
    fb2k::inMainThread([self, change, completion]() {
        auto pm = playlist_manager::get();
        t_size idx = findPlaylist(change.playlistGUID, change.playlistName);
        if (idx == SIZE_MAX) {
            completion(@[]);
            return;
        }

        NSMutableArray<NSString *> *resolvedIDs = [NSMutableArray array];
        NSMutableArray<NSString *> *uniqueISRCs = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *isrcPositions =
            [NSMutableDictionary dictionary];

        t_size count = pm->playlist_get_item_count(idx);
        for (t_size i = 0; i < count; i++) {
            @autoreleasepool {
                metadb_handle_ptr handle = pm->playlist_get_item_handle(idx, i);
                if (!handle.is_valid()) {
                    [resolvedIDs addObject:@""];  // placeholder
                    continue;
                }

                const char *path = handle->get_path();
                auto parsed = tidal::parseURL(std::string(path));
                if (parsed.has_value() && parsed->type == tidal::TidalContentType::Track) {
                    [resolvedIDs addObject:[NSString stringWithUTF8String:parsed->id.c_str()]];
                    continue;
                }

                // Non-tidal track - try to get ISRC
                [resolvedIDs addObject:@""];  // placeholder, may be filled by ISRC lookup

                metadb_info_container::ptr info;
                if (handle->get_info_ref(info)) {
                    // A file the saver downloaded names its TIDAL track. Its
                    // ISRC could resolve to another release of the song.
                    const char *tagged = info->info().meta_get("TIDAL_TRACK_ID", 0);
                    NSString *downloadedID = [JLTidalDownloadLink
                        trackIDForPath:nil tagValue:(tagged ? [NSString stringWithUTF8String:tagged] : nil)];
                    if (downloadedID) {
                        resolvedIDs[resolvedIDs.count - 1] = downloadedID;
                        continue;
                    }
                    const char *isrc = info->info().meta_get("ISRC", 0);
                    if (isrc && strlen(isrc) > 0) {
                        NSString *isrcStr = [NSString stringWithUTF8String:isrc];
                        NSMutableArray<NSNumber *> *positions = isrcPositions[isrcStr];
                        if (!positions) {
                            positions = [NSMutableArray array];
                            isrcPositions[isrcStr] = positions;
                            [uniqueISRCs addObject:isrcStr];
                        }
                        [positions addObject:@(resolvedIDs.count - 1)];
                        tidal::logDebug([[NSString stringWithFormat:@"PlaylistSync: found ISRC %@ for local track %s",
                                          isrcStr, path] UTF8String]);
                    } else {
                        tidal::logDebug([[NSString stringWithFormat:@"PlaylistSync: no ISRC for local track %s, skipping", path] UTF8String]);
                    }
                }
            }
        }

        if (uniqueISRCs.count == 0) {
            // No ISRC lookups needed, filter out empty placeholders
            NSMutableArray<NSString *> *filtered = [NSMutableArray array];
            for (NSString *trackID in resolvedIDs) {
                if (trackID.length > 0) [filtered addObject:trackID];
            }
            completion([filtered copy]);
            return;
        }

        // Resolve unique ISRCs via API off-main with bounded concurrency;
        // each result fans out to every position sharing that ISRC.
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            dispatch_group_t group = dispatch_group_create();
            dispatch_queue_t isrcWriteQueue = dispatch_queue_create("com.foobar2000.tidal.sync.isrcwrite", DISPATCH_QUEUE_SERIAL);
            // Completions run on the URL session's queue, so signaling there
            // cannot deadlock this loop (which runs on a global queue thread).
            dispatch_semaphore_t lookupSlots = dispatch_semaphore_create(4);

            for (NSString *isrc in uniqueISRCs) {
                dispatch_semaphore_wait(lookupSlots, DISPATCH_TIME_FOREVER);
                dispatch_group_enter(group);
                [[JLTidalAPI shared] getTrackByISRC:isrc completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
                    if (tracks.count > 0) {
                        dispatch_sync(isrcWriteQueue, ^{
                            for (NSNumber *pos in isrcPositions[isrc]) {
                                resolvedIDs[pos.unsignedIntegerValue] = tracks.firstObject.trackID;
                            }
                        });
                        tidal::logDebug([[NSString stringWithFormat:@"PlaylistSync: ISRC %@ resolved to track %@",
                                          isrc, tracks.firstObject.trackID] UTF8String]);
                    } else {
                        tidal::logDebug([[NSString stringWithFormat:@"PlaylistSync: ISRC %@ not found on TIDAL",
                                          isrc] UTF8String]);
                    }
                    dispatch_semaphore_signal(lookupSlots);
                    dispatch_group_leave(group);
                }];
            }

            dispatch_group_notify(group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSMutableArray<NSString *> *filtered = [NSMutableArray array];
                for (NSString *trackID in resolvedIDs) {
                    if (trackID.length > 0) [filtered addObject:trackID];
                }
                tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: resolved %lu/%lu tracks (including %lu unique ISRC lookups)",
                                  (unsigned long)filtered.count, (unsigned long)resolvedIDs.count,
                                  (unsigned long)uniqueISRCs.count] UTF8String]);
                completion([filtered copy]);
            });
        });
    });
}

- (void)fetchAndApplyFavoriteAlbums:(JLTidalSyncReport *)report
                        importGroup:(dispatch_group_t)importGroup
                       failureCount:(std::atomic<int> *)failureCount
                         completion:(void (^)(BOOL, NSError *))completion {
    // Find album changes that need track fetching
    NSMutableArray<JLTidalSyncChange *> *albumChanges = [NSMutableArray array];
    for (JLTidalSyncChange *change in report.changes) {
        if (change.changeType == JLTidalSyncChangeTypeCreate &&
            [change.tidalUUID hasPrefix:@"__favalbum_"]) {
            [albumChanges addObject:change];
        }
    }

    if (albumChanges.count == 0) {
        dispatch_async(self.stateQueue, ^{
            [self saveMappings];
        });
        completion(YES, nil);
        return;
    }

    dispatch_group_t group = dispatch_group_create();

    for (JLTidalSyncChange *change in albumChanges) {
        NSString *albumID = [JLTidalSyncPlanner albumIDFromFavoriteAlbumKey:change.tidalUUID];

        dispatch_group_enter(group);
        [[JLTidalAPI shared] getAlbumTracksForAlbumID:albumID completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
            if (tracks.count > 0) {
                fb2k::inMainThread([self, change, tracks, importGroup, failureCount]() {
                    // The playlist Create made: two albums can share a title.
                    // Without a GUID on a host that has them, Create failed.
                    NSString *guid = [self mappedPlaylistGUIDForUUID:change.tidalUUID];
                    t_size idx = findPlaylist(guid, change.playlistName);
                    if (idx != SIZE_MAX && (guid || !playlistGUIDString(idx))) {
                        [self addTracks:tracks toPlaylistIndex:idx
                            importGroup:importGroup failureCount:failureCount];
                    }
                });
            }
            dispatch_group_leave(group);
        }];
    }

    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        dispatch_async(self.stateQueue, ^{
            [self saveMappings];
        });
        completion(YES, nil);
    });
}

- (void)pushTrackChangesForChange:(JLTidalSyncChange *)change
                       completion:(void (^)(NSError *))completion {
    NSString *uuid = change.tidalUUID;
    // Get Tidal's current tracks (all pages, so the diff sees tracks 201+)
    [[JLTidalAPI shared] getAllPlaylistTracksForPlaylistID:uuid
                                                completion:^(NSArray<JLTidalTrack *> *tidalTracks, NSError *error) {
        if (error) {
            completion(error);
            return;
        }

        // Resolve local tracks with ISRC matching
        [self resolveTidalTrackIDsForChange:change completion:^(NSArray<NSString *> *localTrackIDs) {
            NSArray<NSString *> *toAdd =
                [JLTidalSyncPlanner trackIDsToAddFromLocalIDs:localTrackIDs tidalTracks:tidalTracks];

            if (toAdd.count == 0) {
                completion(nil);
                return;
            }

            // Get ETag, then add tracks
            [[JLTidalAPI shared] getPlaylistETagForID:uuid completion:^(NSString *etag, NSError *etagError) {
                if (etagError || !etag) {
                    completion(etagError);
                    return;
                }

                [[JLTidalAPI shared] addTrackIDs:toAdd
                                   toPlaylistID:uuid
                                           etag:etag
                                     completion:^(BOOL success, NSError *addError) {
                    completion(addError);
                }];
            }];
        }];
    }];
}

#pragma mark - Persistence

// Call only from stateQueue (or during single-threaded init) so map reads
// and the file write never race concurrent mutations.
- (void)saveMappings {
    NSError *archiveError = nil;
    NSData *data = [self.syncMap archivedDataWithError:&archiveError];
    if (!data) {
        tidal::logError([[NSString stringWithFormat:@"PlaylistSync: failed to archive mappings: %@",
                          archiveError.localizedDescription] UTF8String]);
    }
    if (data) {
        NSString *path = [self mappingFilePath];
        NSError *writeError = nil;
        if (![data writeToURL:[NSURL fileURLWithPath:path]
                      options:NSDataWritingAtomic
                        error:&writeError]) {
            tidal::logError([[NSString stringWithFormat:@"PlaylistSync: failed to write mappings: %@",
                              writeError.localizedDescription] UTF8String]);
        }
    }
}

- (void)loadMappings {
    NSString *path = [self mappingFilePath];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return;

    NSError *unarchiveError = nil;
    JLTidalSyncMap *map = [JLTidalSyncMap mapWithArchivedData:data error:&unarchiveError];
    if (!map) {
        tidal::logError([[NSString stringWithFormat:@"PlaylistSync: failed to load mappings: %@",
                          unarchiveError.localizedDescription ?: @"not a sync map"] UTF8String]);
        return;
    }
    self.syncMap = map;
}

- (NSString *)mappingFilePath {
    // The fb2k v2 profile is ~/Library/foobar2000-v2, not
    // ~/Library/Application Support/foobar2000-v2. Storing the mapping in the
    // wrong tree meant it did not travel with a copied or restored profile --
    // and because pull records a mapping only on Create, a lost entry never
    // comes back: every pull then reports Unchanged while every push proposes
    // a full remote duplicate.
    NSString *library = NSSearchPathForDirectoriesInDomains(
        NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
    NSString *profileDir = [library stringByAppendingPathComponent:@"foobar2000-v2"];
    NSString *profilePath = [profileDir stringByAppendingPathComponent:@"tidal_sync_map.plist"];

    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:profilePath]) return profilePath;

    // One-time migration from the old Application Support location.
    NSString *appSupport = NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *legacyPath = [[appSupport stringByAppendingPathComponent:@"foobar2000-v2"]
                            stringByAppendingPathComponent:@"tidal_sync_map.plist"];
    if ([fm fileExistsAtPath:legacyPath]) {
        NSError *error = nil;
        [fm createDirectoryAtPath:profileDir withIntermediateDirectories:YES
                       attributes:nil error:nil];
        if ([fm copyItemAtPath:legacyPath toPath:profilePath error:&error]) {
            tidal::logInfo("PlaylistSync: migrated sync map into the foobar2000 profile");
        } else {
            tidal::logError([[NSString stringWithFormat:
                @"PlaylistSync: could not migrate sync map (%@); using the old location",
                error.localizedDescription ?: @"unknown error"] UTF8String]);
            return legacyPath;
        }
    }
    return profilePath;
}

@end
