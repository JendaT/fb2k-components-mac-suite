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
#include "../fb2k_sdk.h"
#include "TidalNamespace.h"
#include "tidal/fb2k/TidalConfig.h"
#import "TidalModels.h"
#import "SyncPlanner.h"
#import "SyncMap.h"
#import "FolderTreeWalker.h"
#import "URLUtils.h"
#import "DownloadLink.h"
#import "../API/TidalAPI.h"
#import "../Integration/TidalPlaylistLock.h"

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

/// The ISRC tag of an entry that is no TIDAL location, normalized; nil without
/// one or when its info is not loaded.
static NSString *fileISRC(const metadb_handle_ptr &handle) {
    metadb_info_container::ptr info;
    if (tidal::isTidalURL(handle->get_path()) || !handle->get_info_ref(info)) return nil;
    const char *value = info->info().meta_get("ISRC", 0);
    return value ? [JLTidalSyncPlanner normalizedISRC:[NSString stringWithUTF8String:value]] : nil;
}

/// As entryTrackID, and a file with neither path nor tag is the track its ISRC
/// leads to in `idsByISRC` (see JLTidalSyncPlanner), if any.
static NSString *entryTrackID(const metadb_handle_ptr &handle, NSDictionary<NSString *, NSString *> *idsByISRC) {
    if (NSString *trackID = entryTrackID(handle)) return trackID;
    NSString *isrc = fileISRC(handle);
    return isrc ? idsByISRC[isrc] : nil;
}

/// Files that stand for a track in a synced playlist, collected before Update
/// or Move replaces its rows, so the re-added TIDAL tracks can be swapped back
/// to them.
struct LocalRows {
    metadb_handle_list handles;
    NSArray<NSString *> *trackIDs = @[];  // one per handle
};

/// Main thread. The playlist's non-TIDAL rows that carry a TIDAL track id or
/// the ISRC of a track in `idsByISRC`, in playlist order.
static LocalRows collectLocalRows(t_size playlistIdx, NSDictionary<NSString *, NSString *> *idsByISRC) {
    LocalRows rows;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(playlistIdx);
    for (t_size i = 0; i < count; i++) {
        @autoreleasepool {
            metadb_handle_ptr handle = pm->playlist_get_item_handle(playlistIdx, i);
            if (handle.is_empty() || tidal::isTidalURL(handle->get_path())) continue;
            NSString *trackID = [JLTidalDownloadLink trackIDForPath:nil tagValue:downloadedTrackTag(handle)];
            NSString *isrc = trackID ? nil : fileISRC(handle);
            if (isrc) trackID = idsByISRC[isrc];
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
// The account the last preview was made for; its apply must be the same.
@property (atomic, copy) NSString *previewUserID;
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
    self.previewUserID = [JLTidalAPI shared].session.userId;
    if (NSError *refusal = [self refusalForPush:NO]) {
        completion(nil, refusal);
        return;
    }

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

        [self fetchTracksOfPlaylists:playlists
                          completion:^(NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *allTracks,
                                       NSSet<NSString *> *failedUUIDs, NSError *firstTrackError) {
            [self finishPullPreviewWithPlaylists:playlists
                             playlistFolderPaths:playlistFolderPaths
                                       allTracks:allTracks
                                     failedUUIDs:failedUUIDs
                                 firstTrackError:firstTrackError
                                       favTracks:favTracks
                                  favTracksError:favTracksError
                                       favAlbums:favAlbums
                                  favAlbumsError:favAlbumsError
                                      completion:completion];
        }];
    });
}

// Tracks for each playlist with bounded concurrency; call on a global queue,
// where the completion runs too. A failure is recorded per playlist and
// excludes it from planning - it must never look like an empty playlist.
- (void)fetchTracksOfPlaylists:(NSArray<JLTidalPlaylist *> *)playlists
                    completion:(void (^)(NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *tracks,
                                         NSSet<NSString *> *failedUUIDs, NSError *firstError))completion {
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
        [[JLTidalAPI shared] getCompletePlaylistTracksForPlaylistID:playlist.playlistUUID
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
        completion([allTracks copy], [failedUUIDs copy], firstTrackError);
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
        // The account may have changed while TIDAL answered.
        if (NSError *refusal = [self refusalForPush:NO]) {
            completion(nil, refusal);
            return;
        }
        NSArray<JLTidalLocalPlaylist *> *localPlaylists = readLocalPlaylists();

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
        JLTidalSyncMap *map = [self syncMapLinkingLocalPlaylists:localPlaylists
                                                     wantedNames:[JLTidalSyncPlanner wantedNamesForSnapshot:snapshot]];
        snapshot.nameToUUID = map.nameToUUID;
        snapshot.uuidToName = map.uuidToName;
        snapshot.uuidToGUID = map.uuidToGUID;

        for (JLTidalLocalPlaylist *local in [JLTidalSyncPlanner localPlaylistsToDiffForSnapshot:snapshot]) {
            [self readTracksOfLocalPlaylist:local];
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
    if ([JLTidalSyncPlanner isEveryPlaylistOfSnapshot:snapshot explainedByChanges:changes]) [self endNeedsPull];

    // Cache for apply phase (successful fetches only - apply can never
    // touch a playlist whose remote state is unknown)
    NSMutableDictionary *cached = [snapshot.tracksByUUID mutableCopy];
    if (!snapshot.favoriteTracksFailed) {
        cached[[JLTidalSyncPlanner favoriteTracksKey]] = snapshot.favoriteTracks;
    }
    self.cachedPlaylistTracks = [cached copy];

    const NSInteger excluded = [JLTidalSyncPlanner unreadCountForSnapshot:snapshot];
    if (excluded > 0) {
        tidal::logError([[NSString stringWithFormat:
            @"PlaylistSync: preview excluded %ld collection(s) whose fetch failed; "
            @"they will not be modified or deleted",
            (long)excluded] UTF8String]);
    }

    JLTidalSyncReport *report = [[JLTidalSyncReport alloc] initWithChanges:changes unreadCount:excluded];
    tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: preview complete - %@",
                     [report summary]] UTF8String]);
    [self logSkippedIn:report];
    completion(report, nil);
}

#pragma mark - Pull from Tidal (Apply)

- (void)applyPullWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL, NSError *))completion {
    tidal::logInfo("PlaylistSync: applying pull from Tidal");
    if (NSError *refusal = [self refusalForPush:NO]) {
        completion(NO, refusal);
        return;
    }
    [self recordUserID];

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
                        // Filled by fetchAndApplyFavoriteAlbums below.
                        if ([JLTidalSyncPlanner isFavoriteAlbumKey:change.tidalUUID]) break;
                        t_size idx = findPlaylist(change.playlistGUID, change.playlistName);
                        if (idx != SIZE_MAX) {
                            [self replaceTracksOfPlaylist:idx uuid:change.tidalUUID
                                              importGroup:importGroup failureCount:failureCount.get()];
                            // Found by name until now.
                            if (change.tidalUUID && ![self mappedPlaylistGUIDForUUID:change.tidalUUID]) {
                                [self recordName:playlistName(idx)
                                    playlistGUID:playlistGUIDString(idx)
                                         forUUID:change.tidalUUID];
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
                        [self unlinkUUID:change.tidalUUID];
                        tidal::logInfo([[NSString stringWithFormat:
                            @"\"%@\" is gone from TIDAL; the playlist you renamed stays and is no longer synced",
                            change.playlistName] UTF8String]);
                        break;

                    case JLTidalSyncChangeTypeRename:
                        [self applyMove:change importGroup:importGroup failureCount:failureCount.get()];
                        break;

                    case JLTidalSyncChangeTypeSkip:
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
                    if (ok) [self endNeedsPull];
                    completion(ok, error);
                });
            }];
        });
    });
}

#pragma mark - Push to Tidal (Preview)

- (void)previewPushToTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion {
    tidal::logInfo("PlaylistSync: previewing push to Tidal");
    self.previewUserID = [JLTidalAPI shared].session.userId;
    if (NSError *refusal = [self refusalForPush:YES]) {
        completion(nil, refusal);
        return;
    }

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
            if (NSError *refusal = [self refusalForPush:YES]) {
                completion(nil, refusal);
                return;
            }
            // Only a Pull knows the folders, so only it links by wanted name.
            JLTidalSyncMap *map = [self syncMapLinkingLocalPlaylists:localPlaylists wantedNames:@{}];
            NSArray<JLTidalSyncChange *> *(^plan)(NSArray<NSArray<JLTidalTrack *> *> *) =
                ^(NSArray<NSArray<JLTidalTrack *> *> *unlinkedTracks) {
                return [JLTidalSyncPlanner pushChangesForLocalPlaylists:localPlaylists
                                                             uuidToName:map.uuidToName
                                                             nameToUUID:map.nameToUUID
                                                             uuidToGUID:map.uuidToGUID
                                                              keptGUIDs:map.keptGUIDs
                                                         tidalPlaylists:tidalPlaylists
                                                         unlinkedTracks:unlinkedTracks];
            };

            // What would be created is compared with the playlists on TIDAL
            // that lead nowhere here; only then are their tracks needed.
            NSMutableSet<NSString *> *created = [NSMutableSet set];
            for (JLTidalSyncChange *change in plan(@[])) {
                if (change.changeType == JLTidalSyncChangeTypeCreate) {
                    [created addObject:change.playlistGUID ?: change.playlistName];
                }
            }
            for (JLTidalLocalPlaylist *local in localPlaylists) {
                if ([created containsObject:local.playlistGUID ?: local.name]) [self readTracksOfLocalPlaylist:local];
            }
            NSArray<JLTidalPlaylist *> *unlinked = created.count == 0 ? @[] :
                [JLTidalSyncPlanner unlinkedPlaylistsOf:tidalPlaylists
                                         localPlaylists:localPlaylists
                                             uuidToName:map.uuidToName
                                             nameToUUID:map.nameToUUID
                                             uuidToGUID:map.uuidToGUID];

            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [self fetchTracksOfPlaylists:unlinked
                                  completion:^(NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *tracks,
                                               NSSet<NSString *> *failedUUIDs, NSError *firstError) {
                    if (firstError) {
                        tidal::logError([[NSString stringWithFormat:
                            @"PlaylistSync: %lu playlist(s) on TIDAL could not be compared: %@",
                            (unsigned long)failedUUIDs.count, firstError.localizedDescription] UTF8String]);
                    }
                    JLTidalSyncReport *report =
                        [[JLTidalSyncReport alloc] initWithChanges:plan(tracks.allValues)
                                                       unreadCount:(NSInteger)failedUUIDs.count];
                    tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: push preview - %@",
                                     [report summary]] UTF8String]);
                    [self logSkippedIn:report];
                    completion(report, nil);
                }];
            });
        });
    }];
}

#pragma mark - Push to Tidal (Apply)

- (void)applyPushWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL, NSError *))completion {
    tidal::logInfo("PlaylistSync: applying push to Tidal");
    if (NSError *refusal = [self refusalForPush:YES]) {
        completion(NO, refusal);
        return;
    }
    [self recordUserID];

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

                // Record and save the mapping as soon as the remote playlist
                // exists, whatever becomes of the rest of this push.
                // Deferring it until after the tracks were added meant that any
                // failure in between -- most realistically a 429 on the ETag
                // probe -- left an empty playlist on the TIDAL account with no
                // local mapping, so the next push created another one.
                [self recordName:change.playlistName
                    playlistGUID:change.playlistGUID
                         forUUID:playlist.playlistUUID];
                dispatch_sync(self.stateQueue, ^{
                    [self saveMappings];
                });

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
        [self replaceTracksOfPlaylist:idx uuid:change.tidalUUID
                          importGroup:importGroup failureCount:failureCount];
    }

    [self recordName:newName playlistGUID:playlistGUIDString(idx) forUUID:change.tidalUUID];
    tidal::logInfo([[NSString stringWithFormat:@"Move: \"%@\" -> \"%@\"%@", oldName, newName,
                     (change.tracksAdded > 0 || change.tracksRemoved > 0) ? @" (tracks re-synced)" : @""] UTF8String]);
}

/// Update and Move, main thread: give the playlist TIDAL's tracks. Its rows go
/// only when the import has delivered the new ones; a failed import leaves it
/// as it is, and the next pull plans it again.
- (void)replaceTracksOfPlaylist:(t_size)playlistIdx
                           uuid:(NSString *)uuid
                    importGroup:(dispatch_group_t)importGroup
                   failureCount:(std::atomic<int> *)failureCount {
    NSArray<JLTidalTrack *> *tracks = uuid ? self.cachedPlaylistTracks[uuid] : nil;
    if (tracks.count == 0) {
        // Not planned: an empty list on TIDAL never empties a playlist.
        tidal::logError("Sync: no tracks for a planned update; playlist left as it is");
        if (failureCount) failureCount->fetch_add(1);
        return;
    }
    [self addTracks:tracks toPlaylistIndex:playlistIdx replacing:YES
        importGroup:importGroup failureCount:failureCount];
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
    bool m_replace;  // the items take the place of the rows the playlist has
    NSDictionary<NSString *, NSString *> *m_idsByISRC = @{};  // of the tracks, for m_replace

    TidalSyncImportNotify(GUID playlistGUID, t_size playlistIndex, bool replace,
                          dispatch_group_t group, std::atomic<int> *failureCount)
        : m_playlistGUID(playlistGUID), m_playlistIndex(playlistIndex),
          m_group(group), m_failureCount(failureCount), m_replace(replace) {}

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() > 0) {
            auto pm = playlist_manager::get();
            t_size idx = resolvePlaylistIndex(m_playlistGUID, m_playlistIndex);
            if (idx < pm->get_playlist_count()) {
                if (m_replace) {
                    replaceRows(idx, items);
                } else {
                    pm->playlist_undo_backup(idx);
                    pm->playlist_insert_items(idx, SIZE_MAX, items, pfc::bit_array_false());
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

    static NSArray<NSString *> *trackIDsOfItems(metadb_handle_list_cref items) {
        NSMutableArray<NSString *> *ids = [NSMutableArray arrayWithCapacity:items.get_count()];
        for (t_size i = 0; i < items.get_count(); i++) {
            NSString *trackID = [JLTidalDownloadLink trackIDForPath:
                                 [NSString stringWithUTF8String:items[i]->get_path()] tagValue:nil];
            [ids addObject:trackID ?: @""];
        }
        return ids;
    }

    void replaceRows(t_size idx, metadb_handle_list_cref items) {
        auto pm = playlist_manager::get();
        NSMutableArray<NSString *> *requested = [NSMutableArray array];
        for (t_size i = 0; i < m_paths.get_count(); i++) {
            NSString *trackID = [JLTidalDownloadLink trackIDForPath:
                                 [NSString stringWithUTF8String:m_paths[i]] tagValue:nil];
            if (trackID) [requested addObject:trackID];
        }
        NSMutableSet<NSString *> *current = [NSMutableSet set];
        const t_size count = pm->playlist_get_item_count(idx);
        for (t_size i = 0; i < count; i++) {
            @autoreleasepool {
                metadb_handle_ptr handle = pm->playlist_get_item_handle(idx, i);
                NSString *trackID = handle.is_valid() ? entryTrackID(handle, m_idsByISRC) : nil;
                if (trackID) [current addObject:trackID];
            }
        }
        NSArray<NSString *> *imported = trackIDsOfItems(items);
        if (![JLTidalSyncPlanner mayReplaceTrackIDs:current withDelivered:imported requested:requested]) {
            tidal::logError([[NSString stringWithFormat:
                @"Sync import: %zu of %zu tracks arrived, not all the playlist has; left as it is",
                (size_t)items.get_count(), (size_t)m_paths.get_count()] UTF8String]);
            if (m_failureCount) m_failureCount->fetch_add(1);
            return;
        }
        metadb_handle_list rows = keepDownloadedFiles(items, imported, collectLocalRows(idx, m_idsByISRC));
        pm->playlist_undo_backup(idx);
        pm->playlist_clear(idx);
        if (pm->playlist_get_item_count(idx) > 0) {
            // Another component's lock: inserting would double the tracks.
            tidal::logError("Sync import: the playlist is locked against removing tracks; left as it is");
            if (m_failureCount) m_failureCount->fetch_add(1);
            return;
        }
        pm->playlist_insert_items(idx, SIZE_MAX, rows, pfc::bit_array_false());
    }

    // TIDAL's order, with each file that stands for a track in its place.
    static metadb_handle_list keepDownloadedFiles(metadb_handle_list_cref items,
                                                  NSArray<NSString *> *importedIDs,
                                                  const LocalRows &localRows) {
        NSArray<NSNumber *> *subst =
            [JLTidalDownloadLink substitutionIndicesForImportedIDs:importedIDs localIDs:localRows.trackIDs];
        metadb_handle_list merged;
        size_t kept = 0;
        for (t_size i = 0; i < items.get_count(); i++) {
            NSUInteger k = i < subst.count ? subst[i].unsignedIntegerValue : NSNotFound;
            if (k != NSNotFound && k < localRows.handles.get_count()) {
                merged.add_item(localRows.handles[k]);
                kept++;
            } else {
                merged.add_item(items[i]);
            }
        }
        if (kept > 0) {
            tidal::logInfo([[NSString stringWithFormat:@"Sync import: kept %zu local file(s) in place of their TIDAL entries",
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
    [self addTracks:tracks toPlaylistIndex:playlistIdx replacing:NO
        importGroup:importGroup failureCount:failureCount];
}

/// `replacing`: the tracks take the place of the playlist's rows, and a file
/// that stands for a track stays in its place (Update and Move).
- (void)addTracks:(NSArray<JLTidalTrack *> *)tracks
  toPlaylistIndex:(t_size)playlistIdx
        replacing:(BOOL)replacing
     importGroup:(dispatch_group_t)importGroup
    failureCount:(std::atomic<int> *)failureCount {
    if (tracks.count == 0) return;

    // fb2k opens an info reader per imported location. Without this, a pull of
    // N tracks issues N authenticated GETs from the loader thread for metadata
    // we already hold fully parsed.
    [[JLTidalStreamResolver shared] seedMetadataForTracks:tracks];

    if (importGroup) dispatch_group_enter(importGroup);
    auto notify = new service_impl_t<TidalSyncImportNotify>(
        capturePlaylistGUID(playlistIdx), playlistIdx, replacing ? true : false, importGroup, failureCount);
    if (replacing) notify->m_idsByISRC = [JLTidalSyncPlanner trackIDsByISRCForTracks:tracks];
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

/// Main thread. Link the map's entries, and on a Pull what TIDAL has without an
/// entry, to the local playlists with their names. A change is saved at once: a
/// playlist renamed after a preview that had nothing to apply would lose its
/// link otherwise. Returns a copy of the map to plan with.
- (JLTidalSyncMap *)syncMapLinkingLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                     wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames {
    __block JLTidalSyncMap *copy = nil;
    NSString *userID = self.previewUserID;
    dispatch_sync(self.stateQueue, ^{
        BOOL changed = [JLTidalSyncPlanner linkLocalPlaylists:localPlaylists
                                                  wantedNames:wantedNames
                                                        inMap:self.syncMap];
        if (changed) {
            [self.syncMap takeUserID:userID];
            [self saveMappings];
        }
        copy = [self.syncMap copy];
    });
    return copy;
}

/// After a lost map: TIDAL's playlists are known again, so a push may run.
- (void)endNeedsPull {
    NSString *userID = self.previewUserID;
    dispatch_sync(self.stateQueue, ^{
        if (!self.syncMap.needsPull) return;
        self.syncMap.needsPull = NO;
        [self.syncMap takeUserID:userID];
        [self saveMappings];
    });
}

/// Why this sync must not go on, or nil. Checked again after every wait: the
/// account can change while TIDAL answers or the preview is open.
- (NSError *)refusalForPush:(BOOL)push {
    NSString *userID = [JLTidalAPI shared].session.userId;
    __block NSString *reason = nil;
    dispatch_sync(self.stateQueue, ^{
        reason = [self.syncMap refusalForUserID:userID push:push];
    });
    if (!reason && ![userID isEqualToString:self.previewUserID]) {
        reason = @"The TIDAL account changed during the sync; nothing was changed. Start it again.";
    }
    return reason ? JLTidalError(JLTidalErrorInternal, reason) : nil;
}

- (void)recordUserID {
    NSString *userID = self.previewUserID;
    dispatch_sync(self.stateQueue, ^{
        [self.syncMap takeUserID:userID];
    });
}

- (void)logSkippedIn:(JLTidalSyncReport *)report {
    for (JLTidalSyncChange *change in report.changes) {
        if (change.changeType != JLTidalSyncChangeTypeSkip) continue;
        tidal::logInfo([[NSString stringWithFormat:@"PlaylistSync: \"%@\" skipped: %@",
                         change.playlistName, change.skipDescription] UTF8String]);
    }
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

- (void)unlinkUUID:(NSString *)uuid {
    if (!uuid) return;
    dispatch_sync(self.stateQueue, ^{
        [self.syncMap unlinkUUID:uuid];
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
- (void)readTracksOfLocalPlaylist:(JLTidalLocalPlaylist *)playlist {
    const t_size playlistIdx = playlist.index;
    const t_size count = (t_size)playlist.itemCount;
    NSMutableSet *set = [NSMutableSet setWithCapacity:count];
    NSInteger otherRows = 0;
    NSMutableArray<NSString *> *otherISRCs = [NSMutableArray array];
    auto pm = playlist_manager::get();

    for (t_size i = 0; i < count; i++) {
        @autoreleasepool {
            metadb_handle_ptr handle = pm->playlist_get_item_handle(playlistIdx, i);
            if (handle.is_valid()) {
                // A downloaded file with its TIDAL_TRACK_ID tag counts as
                // that track, so a playlist whose entries were swapped to
                // the saved files is not flagged for Update.
                NSString *trackID = entryTrackID(handle);
                if (trackID) {
                    [set addObject:trackID];
                } else {
                    otherRows++;
                    if (NSString *isrc = fileISRC(handle)) [otherISRCs addObject:isrc];
                }
            }
        }
    }
    playlist.trackIDs = set;
    playlist.otherRowCount = otherRows;
    playlist.otherRowISRCs = otherISRCs;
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
        if ((change.changeType == JLTidalSyncChangeTypeCreate ||
             change.changeType == JLTidalSyncChangeTypeUpdate) &&
            [JLTidalSyncPlanner isFavoriteAlbumKey:change.tidalUUID]) {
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
        [[JLTidalAPI shared] getCompleteAlbumTracksForAlbumID:albumID
                                                   completion:^(NSArray<JLTidalTrack *> *tracks, NSError *error) {
            if (error) {
                tidal::logError([[NSString stringWithFormat:@"Could not fetch the tracks of \"%@\": %@",
                                  change.playlistName, error.localizedDescription] UTF8String]);
                if (failureCount) failureCount->fetch_add(1);
                dispatch_group_leave(group);
                return;
            }
            fb2k::inMainThread([self, change, tracks, importGroup, failureCount, group]() {
                // The playlist Create made: two albums can share a title.
                // Without a GUID on a host that has them, Create failed.
                NSString *guid = [self mappedPlaylistGUIDForUUID:change.tidalUUID];
                t_size idx = findPlaylist(guid, change.playlistName);
                if (idx != SIZE_MAX && (guid || !playlistGUIDString(idx))) {
                    // Filled only while it is empty, so no track comes twice.
                    if (playlist_manager::get()->playlist_get_item_count(idx) == 0) {
                        [self addTracks:tracks toPlaylistIndex:idx
                            importGroup:importGroup failureCount:failureCount];
                    }
                } else {
                    tidal::logError([[NSString stringWithFormat:@"No playlist for the tracks of \"%@\"",
                                      change.playlistName] UTF8String]);
                    if (failureCount) failureCount->fetch_add(1);
                }
                // Only now: the import must be in its group before the caller
                // waits for that one.
                dispatch_group_leave(group);
            });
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
    [[JLTidalAPI shared] getCompletePlaylistTracksForPlaylistID:uuid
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
    NSError *error = nil;
    if (![self.syncMap writeToFile:[self mappingFilePath] error:&error]) {
        tidal::logError([[NSString stringWithFormat:@"PlaylistSync: failed to write mappings: %@",
                          error.localizedDescription] UTF8String]);
    }
}

- (void)loadMappings {
    NSString *message = nil;
    self.syncMap = [JLTidalSyncMap mapFromFile:[self mappingFilePath] date:[NSDate date] message:&message];
    if (message) {
        tidal::logError([[NSString stringWithFormat:@"PlaylistSync: %@", message] UTF8String]);
        // Written at once: after a restart the missing file would read as a
        // first sync, and a push would create every playlist again.
        [self saveMappings];
    }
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
