//
//  TidalLibrarySaver.mm
//  foo_jl_tidal_mac
//

#import "TidalLibrarySaver.h"
#import <AppKit/AppKit.h>
#include <atomic>
#include <memory>
#include <signal.h>
#include <string>
#include <vector>
#import "../API/TidalAPI.h"
#import "../Core/LibraryLayout.h"
#include "../fb2k_sdk.h"
#include "tidal/fb2k/TidalConfig.h"
#import "../Core/TidalModels.h"
#include "../Core/TidalNamespace.h"
#include "tidal/SaveCancelState.h"
#import "../Services/TidalStreamResolver.h"
#import "TidalDashCache.h"

using tidal::logInfo;
using tidal::logError;
using tidal::logDebug;

static NSString *const kSaverLogPrefix = @"Library save";

static void saverLog(NSString *msg) {
    logInfo([[NSString stringWithFormat:@"%@: %@", kSaverLogPrefix, msg] UTF8String]);
}

static void saverError(NSString *msg) {
    logError([[NSString stringWithFormat:@"%@: %@", kSaverLogPrefix, msg] UTF8String]);
}

namespace {

// One track's result. `path` is the file on disk: the one written, or the
// one already there when the track was skipped because it exists.
struct TrackResult {
    JLTidalSaveOutcome outcome = JLTidalSaveOutcomeFailed;
    NSString *name = nil;  // "Artist - Title" once known, else "Track <id>"
    NSString *reason = nil;
    NSString *path = nil;
    // ffmpeg wrote no tags: a raw container saved without ffmpeg. (An .m4a
    // from ffmpeg has its tags but not TIDAL_TRACK_ID, ISRC or the album id
    // and source tags, which the mp4 muxer drops; those go in afterwards
    // through foobar2000.)
    bool untagged = false;
    // What foobar2000's tag writer puts into an .m4a, once the track and its
    // album are known.
    NSString *tagTrackID = nil;
    NSString *tagISRC = nil;
    NSString *tagAlbumArtist = nil;
    NSString *tagAlbumID = nil;
};

enum class RemuxResult { OK, Failed, Interrupted };

TrackResult makeResult(JLTidalSaveOutcome outcome, NSString *reason, NSString *path = nil) {
    TrackResult r;
    r.outcome = outcome;
    r.reason = reason;
    r.path = path;
    return r;
}

// Main thread. The metadb handle of a local file. An SMB share gives the
// mac-volume://<UUID>/ form here; a bare file:// path would make a second
// metadb entry for the same file. Empty when the path cannot be converted.
metadb_handle_ptr handleForNativePath(const std::string &native) {
    pfc::string8 canonical;
    try {
        filesystem::g_get_canonical_path(("file://" + native).c_str(), canonical);
    } catch (...) {
        canonical.reset();
    }
    if (canonical.is_empty()) return metadb_handle_ptr();
    return metadb::get()->handle_create(canonical.c_str(), 0);
}

// Main thread. Replaces every row of the playlist whose path is one of
// `wanted` with the file at `native`. Matching is by path at this moment,
// never by a captured index: the playlist may have changed since the click.
void swapRowsInPlaylist(const GUID &guid, const std::vector<std::string> &wanted, const std::string &native) {
    playlist_manager_v5::ptr pm5;
    if (!playlist_manager_v5::tryGet(pm5)) {
        logError("Library save: swap needs foobar2000 2.0 (playlist_manager_v5); entries left as they are");
        return;
    }
    const t_size playlist = pm5->find_playlist_by_guid(guid);
    if (playlist == SIZE_MAX) {
        logInfo(("Library save: swap skipped, the playlist is gone: " + native).c_str());
        return;
    }

    auto pm = playlist_manager::get();
    std::vector<t_size> rows;
    const t_size count = pm->playlist_get_item_count(playlist);
    for (t_size i = 0; i < count; i++) {
        metadb_handle_ptr item = pm->playlist_get_item_handle(playlist, i);
        if (item.is_empty()) continue;
        const char *path = item->get_path();
        for (const std::string &w : wanted) {
            if (w == path) {
                rows.push_back(i);
                break;
            }
        }
    }
    if (rows.empty()) {
        logDebug(("Library save: swap found no rows left for " + native).c_str());
        return;
    }

    metadb_handle_ptr handle = handleForNativePath(native);
    if (handle.is_empty()) {
        logError(("Library save: swap could not convert the path, entries left as they are: " + native).c_str());
        return;
    }

    // One undo point per track, before its rows change.
    pm->playlist_undo_backup(playlist);
    size_t swapped = 0;
    for (t_size row : rows) {
        if (pm->playlist_replace_item(playlist, row, handle)) {
            swapped++;
        } else {
            logError(("Library save: the playlist refused to replace row " + std::to_string(row) +
                      " with " + native).c_str());
        }
    }
    if (swapped == 0) return;

    // A file nothing has read yet has no info: the row would show an empty
    // title until playback reads it. Read it in the background.
    metadb_info_container::ptr info;
    if (!handle->get_info_ref(info)) {
        metadb_handle_list unread;
        unread.add_item(handle);
        metadb_io_v2::get()->load_info_async(
            unread, metadb_io::load_info_default, core_api::get_main_window(),
            metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors,
            nullptr);
    }
    logDebug(("Library save: swapped " + std::to_string(swapped) + " row(s) to " + native).c_str());
}

} // anonymous namespace

@implementation JLTidalSwapContext
@end

@implementation JLTidalSaveOptions
@end

@implementation JLTidalLibrarySaver {
    dispatch_queue_t _queue;
    tidal::SaveCancelState _cancelState;
    std::atomic<bool> _quitting;                              // set by shutdown, never reset
    NSMutableDictionary<NSString *, NSString *> *_genreMap;  // key -> "[Collection]", queue-confined
    NSString *_ffmpegPath;                                    // resolved once, may be nil
    BOOL _ffmpegProbed;
    NSHashTable<id<JLTidalSaverObserver>> *_observers;        // main thread only
}

+ (instancetype)shared {
    static JLTidalLibrarySaver *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[JLTidalLibrarySaver alloc] init]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("com.foobar2000.tidal.librarysaver", DISPATCH_QUEUE_SERIAL);
        _quitting.store(false);
        _observers = [NSHashTable weakObjectsHashTable];
    }
    return self;
}

- (void)shutdown {
    _quitting.store(true);
}

- (void)cancelAll {
    _cancelState.cancelAll();
}

- (BOOL)isQuitting {
    return _quitting.load();
}

- (void)addObserver:(id<JLTidalSaverObserver>)observer {
    [_observers addObject:observer];
}

- (void)removeObserver:(id<JLTidalSaverObserver>)observer {
    [_observers removeObject:observer];
}

- (NSArray<id<JLTidalSaverObserver>> *)observerSnapshot {
    return _observers.allObjects;
}

// Any thread. Runs `event` for each observer on the main thread, FIFO with
// the swaps. Nothing is delivered once the component is quitting.
- (void)post:(void (^)(id<JLTidalSaverObserver> observer))event {
    if (_quitting.load()) return;
    void (^heapEvent)(id<JLTidalSaverObserver>) = [event copy];
    fb2k::inMainThread([self, heapEvent]() {
        if ([self isQuitting]) return;
        for (id<JLTidalSaverObserver> observer in [self observerSnapshot]) heapEvent(observer);
    });
}

- (void)postBatchEnded:(uint64_t)seq
           unprocessed:(NSUInteger)unprocessed
               outcome:(JLTidalSaveOutcome)outcome
                reason:(NSString *)reason {
    const NSUInteger batchID = (NSUInteger)seq;
    [self post:^(id<JLTidalSaverObserver> o) {
        if ([o respondsToSelector:@selector(saverDidEndBatch:unprocessed:outcome:reason:)]) {
            [o saverDidEndBatch:batchID unprocessed:unprocessed outcome:outcome reason:reason];
        }
    }];
}

- (void)postTrackStarted:(uint64_t)seq index:(NSUInteger)index name:(NSString *)name {
    const NSUInteger batchID = (NSUInteger)seq;
    [self post:^(id<JLTidalSaverObserver> o) {
        if ([o respondsToSelector:@selector(saverBatch:didStartTrack:name:)]) {
            [o saverBatch:batchID didStartTrack:index name:name];
        }
    }];
}

// Any thread. YES once the batch was cancelled or the component is quitting.
- (BOOL)shouldStopBatch:(uint64_t)seq {
    return _quitting.load() || _cancelState.isCancelled(seq);
}

// Splits the "<trackID>|<QUALITY>" form the save menu produces.
static void splitPinnedTrackKey(NSString *key, NSString **outTrackID,
                                JLTidalQuality *outQuality, BOOL *outHasQuality) {
    *outHasQuality = NO;
    NSRange bar = [key rangeOfString:@"|"];
    if (bar.location == NSNotFound) {
        *outTrackID = key;
        return;
    }
    *outTrackID = [key substringToIndex:bar.location];
    NSString *token = [key substringFromIndex:NSMaxRange(bar)];
    JLTidalQuality parsedQuality;
    if (JLTidalQualityFromString(token, &parsedQuality)) {
        *outQuality = parsedQuality;
        *outHasQuality = YES;
    }
}

#pragma mark - Entry point

- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs {
    [self saveTrackIDs:trackIDs toFolder:nil options:[[JLTidalSaveOptions alloc] init]];
}

- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs toFolder:(NSString *)folder {
    JLTidalSaveOptions *options = [[JLTidalSaveOptions alloc] init];
    options.target = JLTidalSaveTargetFolder;
    [self saveTrackIDs:trackIDs toFolder:folder options:options];
}

- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs
            toFolder:(NSString *)folder
             options:(JLTidalSaveOptions *)options {
    if (trackIDs.count == 0 || _quitting.load()) return;
    if (options.target != JLTidalSaveTargetLibrary && folder.length == 0) return;

    // The worker reads its own copy, so a caller reusing the object cannot
    // change a queued batch.
    JLTidalSaveOptions *batchOptions = [[JLTidalSaveOptions alloc] init];
    batchOptions.target = options.target;
    batchOptions.flat = options.flat && options.target == JLTidalSaveTargetFolder;
    batchOptions.swap = options.swap;
    NSArray<NSString *> *entries = [trackIDs copy];
    NSString *destination = [folder copy];
    const uint64_t seq = _cancelState.enqueue();
    const NSUInteger batchID = (NSUInteger)seq, count = entries.count;
    [self post:^(id<JLTidalSaverObserver> o) {
        if ([o respondsToSelector:@selector(saverDidQueueBatch:trackCount:)]) {
            [o saverDidQueueBatch:batchID trackCount:count];
        }
    }];
    dispatch_async(_queue, ^{
        [self runBatch:entries folder:destination options:batchOptions seq:seq];
    });
}

- (void)runBatch:(NSArray<NSString *> *)trackIDs
          folder:(nullable NSString *)folder
         options:(JLTidalSaveOptions *)options
             seq:(uint64_t)seq {
    if ([self shouldStopBatch:seq]) {
        saverLog([NSString stringWithFormat:@"batch of %lu track(s) dropped (cancelled)",
                  (unsigned long)trackIDs.count]);
        [self postBatchEnded:seq unprocessed:trackIDs.count outcome:JLTidalSaveOutcomeCancelled reason:nil];
        return;
    }
    // Belt and braces: the menu is already gated, but never download when the
    // hidden feature flag is off (docs/hidden-options.md).
    if (!tidal::TidalConfig::isDownloadFeatureEnabled()) {
        saverError(@"library download is disabled (tidal.TI_download_on is not set)");
        [self postBatchEnded:seq unprocessed:trackIDs.count outcome:JLTidalSaveOutcomeFailed
                      reason:@"downloads are turned off"];
        return;
    }
    const BOOL library = options.target == JLTidalSaveTargetLibrary;
    NSString *root = library
        ? [NSString stringWithUTF8String:tidal::TidalConfig::getLibraryRoot().c_str()]
        : folder;
    if (root.length == 0) {
        saverError(@"no library root configured (Preferences > Tidal > Library)");
        [self postBatchEnded:seq unprocessed:trackIDs.count outcome:JLTidalSaveOutcomeFailed
                      reason:@"no library folder set"];
        return;
    }
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:root isDirectory:&isDir] || !isDir) {
        saverError([NSString stringWithFormat:@"%@ not reachable: %@",
                    library ? @"library root" : @"folder", root]);
        [self postBatchEnded:seq unprocessed:trackIDs.count outcome:JLTidalSaveOutcomeFailed
                      reason:[NSString stringWithFormat:@"folder not reachable: %@", root]];
        return;
    }
    {
        const NSUInteger batchID = (NSUInteger)seq;
        NSString *destination = [root copy];
        [self post:^(id<JLTidalSaverObserver> o) {
            if ([o respondsToSelector:@selector(saverDidStartBatch:destination:)]) {
                [o saverDidStartBatch:batchID destination:destination];
            }
        }];
    }

    // The genre map only routes the library layout.
    if (library) [self loadGenreMap];
    saverLog([NSString stringWithFormat:@"starting batch of %lu track(s) -> %@",
              (unsigned long)trackIDs.count, root]);

    NSInteger saved = 0, skipped = 0, failed = 0, cancelled = 0, untagged = 0;
    NSUInteger unprocessed = 0;
    // Album ID -> JLTidalAlbum, or NSNull for a failed lookup: one lookup
    // per album for the whole batch.
    NSMutableDictionary<NSString *, id> *albumCache = [NSMutableDictionary dictionary];
    const NSUInteger flatWidth = [JLTidalLibraryLayout flatPositionWidthForCount:trackIDs.count];
    // Entries arrive as "<trackID>" or "<trackID>|<QUALITY>" (see the save menu).
    for (NSUInteger i = 0; i < trackIDs.count; i++) {
        if ([self shouldStopBatch:seq]) {
            unprocessed = trackIDs.count - i;
            cancelled += (NSInteger)unprocessed;
            saverLog(@"cancelled; abandoning remaining tracks");
            break;
        }
        NSString *entry = trackIDs[i];
        NSString *trackID = nil;
        JLTidalQuality pinned = JLTidalQualityLow;
        BOOL hasPin = NO;
        splitPinnedTrackKey(entry, &trackID, &pinned, &hasPin);
        [self postTrackStarted:seq index:i name:[NSString stringWithFormat:@"Track %@", trackID]];
        TrackResult result = [self saveOneTrackID:trackID
                                             root:root
                                          quality:pinned
                                       hasQuality:hasPin
                                           target:options.target
                                     flatPosition:options.flat ? i + 1 : 0
                                        flatWidth:flatWidth
                                       albumCache:albumCache
                                            index:i
                                              seq:seq];
        // An .m4a gets its TIDAL id through foobar2000 before its rows swap,
        // so Pull sees the tag the moment the row changes. One already there
        // (skipped) is tagged too; the filter leaves a tagged file alone.
        bool unprotected = false;
        const bool landed = result.path &&
            (result.outcome == JLTidalSaveOutcomeSaved || result.outcome == JLTidalSaveOutcomeSkipped);
        if (landed && [result.path.pathExtension.lowercaseString isEqualToString:@"m4a"]) {
            const BOOL tagged = [self writeIDTagsToFile:result.path
                                                trackID:result.tagTrackID
                                                   isrc:result.tagISRC
                                            albumArtist:result.tagAlbumArtist
                                                albumID:result.tagAlbumID];
            unprotected = !tagged;
            if (!tagged && !_quitting.load()) {
                saverError([NSString stringWithFormat:
                            @"could not write the TIDAL_TRACK_ID tag, not protected from Pull: %@",
                            [self relPath:result.path root:root]]);
            }
        } else if (result.outcome == JLTidalSaveOutcomeSaved && result.untagged) {
            unprotected = true;
        }
        if (landed && unprotected) untagged++;
        {
            const NSUInteger batchID = (NSUInteger)seq;
            NSString *name = result.name ?: [NSString stringWithFormat:@"Track %@", trackID];
            const JLTidalSaveOutcome outcome = result.outcome;
            NSString *reason = result.reason;
            [self post:^(id<JLTidalSaverObserver> o) {
                if ([o respondsToSelector:@selector(saverBatch:didEndTrack:name:outcome:reason:)]) {
                    [o saverBatch:batchID didEndTrack:i name:name outcome:outcome reason:reason];
                }
            }];
        }
        switch (result.outcome) {
            case JLTidalSaveOutcomeSaved: saved++; break;
            case JLTidalSaveOutcomeSkipped: skipped++; break;
            case JLTidalSaveOutcomeFailed: failed++; break;
            case JLTidalSaveOutcomeCancelled: cancelled++; break;
        }
        if (result.path && options.swap &&
            (result.outcome == JLTidalSaveOutcomeSaved || result.outcome == JLTidalSaveOutcomeSkipped)) {
            [self scheduleSwapForKey:entry file:result.path context:options.swap];
        }
    }
    NSString *summary = [NSString stringWithFormat:@"done — %ld saved, %ld skipped, %ld failed",
                         (long)saved, (long)skipped, (long)failed];
    if (cancelled > 0) summary = [summary stringByAppendingFormat:@", %ld cancelled", (long)cancelled];
    saverLog(summary);
    if (untagged > 0) {
        // Once per batch, only for failures. Pull and Push recognise a saved
        // file by its TIDAL_TRACK_ID tag; without it, a Pull that updates the
        // playlist puts the tidal:// entry back in its place.
        saverLog([NSString stringWithFormat:
                  @"%ld file(s) have no TIDAL_TRACK_ID tag (the tag write failed, or saved without "
                  @"ffmpeg); a Pull that updates their playlist replaces them with the tidal:// entries again",
                  (long)untagged]);
    }
    // After every swap of the batch was queued, so it arrives after them.
    [self postBatchEnded:seq unprocessed:unprocessed outcome:JLTidalSaveOutcomeCancelled reason:nil];
}

// `target` Library: the music.hq layout under `root`. Folder and Intake:
// `root` is the destination and the album goes straight into it -- no
// genre collection, no artist level, no prompt. `flatPosition` > 0 (Folder
// only): the file goes straight into `root` as "NN - Artist - Title".
// Album folders and tags follow the album lookup (see albumForID:), so the
// tracks of one album share a folder whoever performs each of them.
- (TrackResult)saveOneTrackID:(NSString *)trackID
                         root:(NSString *)root
                      quality:(JLTidalQuality)quality
                   hasQuality:(BOOL)hasQuality
                       target:(JLTidalSaveTarget)target
                 flatPosition:(NSUInteger)flatPosition
                    flatWidth:(NSUInteger)flatWidth
                   albumCache:(NSMutableDictionary<NSString *, id> *)albumCache
                        index:(NSUInteger)index
                          seq:(uint64_t)seq {
    JLTidalTrack *track = [self fetchMetadataForTrackID:trackID];
    if (!track) {
        if ([self shouldStopBatch:seq]) return makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
        saverError([NSString stringWithFormat:@"metadata fetch failed for track %@", trackID]);
        return makeResult(JLTidalSaveOutcomeFailed, @"metadata fetch failed");
    }
    NSString *displayName = [NSString stringWithFormat:@"%@ - %@", track.artist ?: @"?", track.displayTitle];
    [self postTrackStarted:seq index:index name:displayName];

    // Never the track artist instead: one album would split into a folder
    // per track artist.
    JLTidalAlbum *lookup = track.albumID.length ? [self albumForID:track.albumID cache:albumCache seq:seq] : nil;
    if (!lookup && [self shouldStopBatch:seq]) {
        TrackResult cancelled = makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
        cancelled.name = displayName;
        return cancelled;
    }
    JLTidalSaveAlbum *album = [JLTidalLibraryLayout saveAlbumForTrackAlbumID:track.albumID
                                                             trackAlbumTitle:track.album
                                                                  trackTitle:track.title
                                                                lookupArtist:lookup.artist
                                                                 lookupTitle:lookup.title
                                                           lookupReleaseDate:lookup.releaseDate];
    if (!album) {
        NSString *why = track.albumID.length == 0 ? @"the track has no album ID"
                      : lookup ? [NSString stringWithFormat:@"album %@ has no artist", track.albumID]
                      : [NSString stringWithFormat:@"album %@ could not be looked up", track.albumID];
        saverError([NSString stringWithFormat:@"album lookup failed (%@): %@", why, displayName]);
        TrackResult failed = makeResult(JLTidalSaveOutcomeFailed, @"album lookup failed");
        failed.name = displayName;
        return failed;
    }

    TrackResult result = [self saveTrack:track
                                 trackID:trackID
                                   album:album
                                    root:root
                                 quality:quality
                              hasQuality:hasQuality
                                  target:target
                            flatPosition:flatPosition
                               flatWidth:flatWidth
                                     seq:seq];
    result.name = displayName;
    result.tagTrackID = track.trackID.length ? track.trackID : trackID;
    result.tagISRC = track.isrc;
    result.tagAlbumArtist = album.artist;
    result.tagAlbumID = album.albumID;
    return result;
}

// The rest of saveOneTrackID: once the metadata and the album are in.
- (TrackResult)saveTrack:(JLTidalTrack *)track
                 trackID:(NSString *)trackID
                   album:(JLTidalSaveAlbum *)album
                    root:(NSString *)root
                 quality:(JLTidalQuality)quality
              hasQuality:(BOOL)hasQuality
                  target:(JLTidalSaveTarget)target
            flatPosition:(NSUInteger)flatPosition
               flatWidth:(NSUInteger)flatWidth
                     seq:(uint64_t)seq {

    NSString *albumArtist = album.artist;
    const BOOL isVA = album.isCompilation;
    NSString *year = album.year;
    NSString *albumDir;

    if (flatPosition > 0) {
        albumDir = root;
    } else if (target != JLTidalSaveTargetLibrary) {
        albumDir = [root stringByAppendingPathComponent:
                    [JLTidalLibraryLayout albumFolderNameForArtist:albumArtist
                                                              year:year
                                                        albumTitle:album.title
                                                     isCompilation:isVA]];
    } else {
        NSString *displayName = isVA
            ? [NSString stringWithFormat:@"VA album \"%@\"", album.title]
            : albumArtist;

        NSString *collection = [self resolveCollectionForKey:[JLTidalLibraryLayout genreKeyForSaveAlbum:album]
                                                 displayName:displayName
                                                        root:root
                                                         seq:seq];
        if (collection.length == 0) {
            if ([self shouldStopBatch:seq]) return makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
            saverLog([NSString stringWithFormat:@"skipped (no collection chosen): %@ - %@",
                      track.artist ?: @"?", track.title]);
            return makeResult(JLTidalSaveOutcomeSkipped, @"no genre collection chosen");
        }

        NSString *collectionDir = [root stringByAppendingPathComponent:collection];
        NSString *artistFolder = nil;
        if (!isVA) {
            NSArray<NSString *> *listing = [[NSFileManager defaultManager]
                                            contentsOfDirectoryAtPath:collectionDir error:nil] ?: @[];
            artistFolder = [JLTidalLibraryLayout artistFolderInListing:listing artist:albumArtist];
        }

        NSString *albumRel = [JLTidalLibraryLayout albumPathForArtist:albumArtist
                                                                 year:year
                                                           albumTitle:album.title
                                                        isCompilation:isVA
                                                         artistFolder:artistFolder];
        albumDir = [collectionDir stringByAppendingPathComponent:albumRel];
    }

    // Resolve the stream before deciding the extension (DASH FLAC vs direct)
    JLTidalPlaybackInfo *info = [self resolveStreamForTrackID:trackID
                                                      quality:quality
                                                   hasQuality:hasQuality];
    if (!info) {
        if ([self shouldStopBatch:seq]) return makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
        saverError([NSString stringWithFormat:@"stream resolution failed: %@ - %@",
                    track.artist ?: @"?", track.title]);
        return makeResult(JLTidalSaveOutcomeFailed, @"stream unavailable");
    }

    BOOL isDASH = info.dashSegmentCount > 0 && info.dashMediaTemplate.length > 0;
    NSString *ffmpeg = [self ffmpegPath];
    BOOL codecIsFLAC = [[info.codec uppercaseString] isEqualToString:@"FLAC"];

    // Target extension: DASH FLAC remuxes to .flac (needs ffmpeg; the raw
    // blob is fMP4, saved as .m4a without it). Direct URLs keep their
    // native container.
    NSString *ext;
    if (isDASH) {
        ext = ffmpeg ? @"flac" : @"m4a";
    } else {
        ext = codecIsFLAC ? @"flac" : @"m4a";
    }

    NSString *(^nameWithExtension)(NSString *) = ^NSString *(NSString *extension) {
        if (flatPosition > 0) {
            return [JLTidalLibraryLayout flatFileNameForArtist:track.artist
                                                         title:track.displayTitle
                                                      position:flatPosition
                                                         width:flatWidth
                                                     extension:extension];
        }
        return [JLTidalLibraryLayout trackFileNameForNumber:track.trackNumber
                                                 discNumber:track.discNumber
                                                      title:track.displayTitle
                                                  extension:extension];
    };
    NSString *fileName = nameWithExtension(ext);
    NSString *finalPath = [albumDir stringByAppendingPathComponent:fileName];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:finalPath]) {
        saverLog([NSString stringWithFormat:@"exists, skipping: %@", [self relPath:finalPath root:root]]);
        return makeResult(JLTidalSaveOutcomeSkipped, @"exists", finalPath);
    }

    NSData *audio;
    if (isDASH) {
        audio = [[JLTidalDashCache shared] blobForTrackID:trackID
                                                  quality:info.quality
                                            mediaTemplate:info.dashMediaTemplate
                                             segmentCount:info.dashSegmentCount
                                              isCancelled:^BOOL{ return [self shouldStopBatch:seq]; }];
    } else if (info.streamURL) {
        audio = [self downloadURL:info.streamURL seq:seq];
    } else {
        audio = nil;
    }
    if (audio.length == 0) {
        // An interrupted download is the Cancel's doing, not a failure.
        if ([self shouldStopBatch:seq]) return makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
        saverError([NSString stringWithFormat:@"download failed: %@ - %@",
                    track.artist ?: @"?", track.title]);
        return makeResult(JLTidalSaveOutcomeFailed, @"download failed");
    }

    NSError *err = nil;
    if (![fm createDirectoryAtPath:albumDir withIntermediateDirectories:YES attributes:nil error:&err]) {
        saverError([NSString stringWithFormat:@"cannot create %@: %@", albumDir, err.localizedDescription]);
        return makeResult(JLTidalSaveOutcomeFailed, @"cannot create the album folder");
    }

    BOOL wroteTagged = NO;
    if (ffmpeg) {
        NSString *partPath = [albumDir stringByAppendingPathComponent:
                              [JLTidalLibraryLayout partFileNameForFileName:fileName]];
        RemuxResult remux = [self remuxData:audio
                             inputExtension:(isDASH || !codecIsFLAC) ? @"mp4" : @"flac"
                                     output:partPath
                                   metadata:[self tagsForTrack:track album:album]
                                     ffmpeg:ffmpeg
                                        seq:seq];
        if (remux == RemuxResult::Interrupted) return makeResult(JLTidalSaveOutcomeCancelled, @"cancelled");
        if (remux == RemuxResult::OK) {
            if (![self finishPart:partPath as:finalPath]) {
                return makeResult(JLTidalSaveOutcomeFailed, @"could not rename the finished file");
            }
            wroteTagged = YES;
        }
    }
    if (!wroteTagged) {
        // Raw fallback: correct container extension, no tags
        NSString *rawExt = (isDASH || !codecIsFLAC) ? @"m4a" : @"flac";
        NSString *rawName = nameWithExtension(rawExt);
        finalPath = [albumDir stringByAppendingPathComponent:rawName];
        if ([fm fileExistsAtPath:finalPath]) {
            saverLog([NSString stringWithFormat:@"exists, skipping: %@", [self relPath:finalPath root:root]]);
            return makeResult(JLTidalSaveOutcomeSkipped, @"exists", finalPath);
        }
        NSString *partPath = [albumDir stringByAppendingPathComponent:
                              [JLTidalLibraryLayout partFileNameForFileName:rawName]];
        [fm removeItemAtPath:partPath error:nil];  // stale from an earlier interrupted run
        if (![audio writeToFile:partPath options:0 error:&err]) {
            [fm removeItemAtPath:partPath error:nil];
            saverError([NSString stringWithFormat:@"write failed: %@ (%@)", finalPath, err.localizedDescription]);
            return makeResult(JLTidalSaveOutcomeFailed, @"write failed");
        }
        if (![self finishPart:partPath as:finalPath]) {
            return makeResult(JLTidalSaveOutcomeFailed, @"could not rename the finished file");
        }
        if (ffmpeg) {
            saverError([NSString stringWithFormat:@"ffmpeg remux failed, saved raw container instead: %@",
                        [self relPath:finalPath root:root]]);
        } else {
            saverLog(@"ffmpeg not found — saved raw container without tags");
        }
    }

    // A flat folder holds many albums: one cover.jpg would show one album's
    // art for all of them. The tags are the same either way.
    if (flatPosition == 0) [self ensureCoverInAlbumDir:albumDir track:track seq:seq];
    saverLog([NSString stringWithFormat:@"saved (%@): %@",
              info.qualityDescription, [self relPath:finalPath root:root]]);
    TrackResult saved = makeResult(JLTidalSaveOutcomeSaved, nil, finalPath);
    saved.untagged = !wroteTagged;
    return saved;
}

// Moves a complete ".part" file to its final name. The move fails rather
// than replace a file that appeared meanwhile. The part file never stays.
- (BOOL)finishPart:(NSString *)partPath as:(NSString *)finalPath {
    NSError *err = nil;
    if ([[NSFileManager defaultManager] moveItemAtPath:partPath toPath:finalPath error:&err]) return YES;
    [[NSFileManager defaultManager] removeItemAtPath:partPath error:nil];
    saverError([NSString stringWithFormat:@"could not rename the finished file to %@: %@",
                finalPath, err.localizedDescription]);
    return NO;
}

- (NSString *)relPath:(NSString *)path root:(NSString *)root {
    NSString *prefix = [root stringByAppendingString:@"/"];
    return [path hasPrefix:prefix] ? [path substringFromIndex:prefix.length] : path;
}

#pragma mark - Tags through foobar2000

// Worker queue. Writes TIDAL_TRACK_ID (and ISRC when known) into a finished
// file with foobar2000's own tag writer: ffmpeg's mp4 muxer drops both, and
// without the id a Pull that updates the playlist puts the tidal:// entry
// back. Also writes the album artist, the album id and the source tag
// (LibraryLayout.h), which intake reads; an ffmpeg-less raw .m4a has none
// of them otherwise. Waits for the write (at most 30 s, less on quit), so
// the swap and the batch end stay after it. YES when the file carries the
// tags afterwards.
- (BOOL)writeIDTagsToFile:(NSString *)nativePath
                  trackID:(NSString *)trackID
                     isrc:(NSString *)isrc
              albumArtist:(NSString *)albumArtist
                  albumID:(NSString *)albumID {
    if (trackID.length == 0 || nativePath.length == 0 || _quitting.load()) return NO;

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    auto succeeded = std::make_shared<std::atomic<bool>>(false);
    auto alreadyTagged = std::make_shared<std::atomic<bool>>(false);
    // Copies only: the filter runs on the tag writer's thread. Field name
    // and value pairs, each set when the file differs; empty values skipped.
    const std::string native(nativePath.UTF8String);
    std::vector<std::pair<std::string, std::string>> fields;
    auto addField = [&fields](NSString *name, NSString *value) {
        if (value.length) fields.emplace_back(name.UTF8String, value.UTF8String);
    };
    addField(@"TIDAL_TRACK_ID", trackID);
    addField(@"ISRC", isrc);
    addField(@"ALBUM ARTIST", albumArtist);  // foobar2000's name for ALBUMARTIST / aART
    addField(JLTidalTagAlbumID, albumID);
    addField(JLTidalTagSource, JLTidalTagSourceValue);

    fb2k::inMainThread([self, done, succeeded, alreadyTagged, native, fields]() {
        if ([self isQuitting]) {
            dispatch_semaphore_signal(done);
            return;
        }
        metadb_handle_ptr handle = handleForNativePath(native);
        if (handle.is_empty()) {
            logError(("Library save: tag write could not convert the path: " + native).c_str());
            dispatch_semaphore_signal(done);
            return;
        }
        auto filter = file_info_filter::create(
            [fields, alreadyTagged](trackRef, t_filestats, file_info &info) -> bool {
                bool changed = false;
                for (const auto &field : fields) {
                    const char *current = info.meta_get(field.first.c_str(), 0);
                    if (current == nullptr || field.second != current) {
                        info.meta_set(field.first.c_str(), field.second.c_str());
                        changed = true;
                    }
                }
                if (!changed) alreadyTagged->store(true);
                return changed;
            });
        // on_completion always runs on the main thread.
        auto notify = fb2k::makeCompletionNotify([done, succeeded, alreadyTagged](unsigned status) {
            succeeded->store(status == metadb_io_v2::update_info_success || alreadyTagged->load());
            dispatch_semaphore_signal(done);
        });
        metadb_handle_list list;
        list.add_item(handle);
        try {
            metadb_io_v2::get()->update_info_async(
                list, filter, core_api::get_main_window(),
                metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_no_errors |
                    metadb_io_v2::op_flag_delay_ui,
                notify);
        } catch (const std::exception &e) {
            logError((std::string("Library save: tag write did not start: ") + e.what()).c_str());
            dispatch_semaphore_signal(done);
        }
    });

    // 30 s in half-second steps, so a quit does not wait out the rest.
    for (int step = 0; step < 60; step++) {
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC)) == 0) {
            if (alreadyTagged->load()) logDebug(("Library save: tag already present: " + native).c_str());
            return succeeded->load();
        }
        if (_quitting.load()) return NO;
    }
    saverError([NSString stringWithFormat:@"tag write did not finish within 30 s: %@", nativePath]);
    return NO;
}

#pragma mark - Playlist swap

// Worker queue. Hands one finished file to the main thread, which points
// the captured playlist's rows of that track at it.
- (void)scheduleSwapForKey:(NSString *)key file:(NSString *)nativePath context:(JLTidalSwapContext *)context {
    NSSet<NSString *> *paths = context.pathsByKey[key];
    if (paths.count == 0 || context.playlistGUID.length != sizeof(GUID) || _quitting.load()) return;
    GUID guid;
    memcpy(&guid, context.playlistGUID.bytes, sizeof(GUID));
    std::vector<std::string> wanted;
    for (NSString *p in paths) wanted.emplace_back(p.UTF8String);
    std::string native(nativePath.UTF8String);
    fb2k::inMainThread([self, guid, wanted, native]() {
        // A swap still pending at quit is dropped.
        if ([self isQuitting]) return;
        swapRowsInPlaylist(guid, wanted, native);
    });
}

#pragma mark - Genre collection resolution

// Resolution order: existing artist folder on disk > remembered choice >
// prompt (remembered afterwards). Returns "[Collection]" or nil (skip).
- (NSString *)resolveCollectionForKey:(NSString *)key
                          displayName:(NSString *)displayName
                                 root:(NSString *)root
                                  seq:(uint64_t)seq {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *rootListing = [fm contentsOfDirectoryAtPath:root error:nil] ?: @[];
    NSArray<NSString *> *collections = [JLTidalLibraryLayout collectionNamesFromListing:rootListing];

    // 1. The existing curation on disk wins: an artist folder in some
    //    collection pins the artist there. (VA keys never match folders.)
    if (![key hasPrefix:@"va-album:"]) {
        for (NSString *collection in collections) {
            NSString *dir = [root stringByAppendingPathComponent:collection];
            NSArray<NSString *> *listing = [fm contentsOfDirectoryAtPath:dir error:nil] ?: @[];
            if ([JLTidalLibraryLayout artistFolderInListing:listing artist:key]) {
                logDebug([[NSString stringWithFormat:@"Library save: %@ pinned to %@ by existing artist folder",
                           displayName, collection] UTF8String]);
                return collection;
            }
        }
    }

    // 2. Remembered choice
    NSString *remembered = _genreMap[key];
    if (remembered.length > 0) return remembered;

    // 3. Ask once, remember forever
    NSString *chosen = [self promptForCollectionNamed:displayName collections:collections seq:seq];
    if (chosen.length > 0) {
        _genreMap[key] = chosen;
        [self persistGenreMap];
    }
    return chosen;
}

// Blocks the worker queue while the user answers on the main thread.
// Returns "[Collection]" or nil (skip / cancel batch).
- (NSString *)promptForCollectionNamed:(NSString *)displayName
                           collections:(NSArray<NSString *> *)collections
                                   seq:(uint64_t)seq {
    if ([self shouldStopBatch:seq]) return nil;
    __block NSString *result = nil;
    __block BOOL cancelAll = NO;
    dispatch_sync(dispatch_get_main_queue(), ^{
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = [NSString stringWithFormat:@"Genre collection for %@", displayName];
        alert.informativeText = @"Pick the music.hq genre collection this belongs to. "
                                @"The choice is remembered for future saves.";
        [alert addButtonWithTitle:@"Save"];
        [alert addButtonWithTitle:@"Skip"];
        [alert addButtonWithTitle:@"Cancel Remaining"];

        NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(0, 0, 280, 26)];
        [combo addItemsWithObjectValues:collections];
        combo.completes = YES;
        if (collections.count > 0) combo.stringValue = collections[0];
        alert.accessoryView = combo;
        [alert.window setInitialFirstResponder:combo];

        NSModalResponse response = [alert runModal];
        if (response == NSAlertFirstButtonReturn) {
            NSString *value = [combo.stringValue stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]];
            if (value.length > 0) {
                // User input flows into directory creation under the library
                // root; sanitize so path separators cannot escape it.
                NSString *inner = [value stringByTrimmingCharactersInSet:
                                   [NSCharacterSet characterSetWithCharactersInString:@"[]"]];
                inner = [JLTidalLibraryLayout sanitizeComponent:inner];
                result = [NSString stringWithFormat:@"[%@]", inner];
            }
        } else if (response == NSAlertThirdButtonReturn) {
            cancelAll = YES;
        }
    });
    if (cancelAll) _cancelState.cancelAll();
    return result;
}

- (void)loadGenreMap {
    if (_genreMap) return;
    _genreMap = [NSMutableDictionary dictionary];
    std::string json = tidal::TidalConfig::getGenreMapJSON();
    NSData *data = [[NSString stringWithUTF8String:json.c_str()]
                    dataUsingEncoding:NSUTF8StringEncoding];
    if (data) {
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([parsed isKindOfClass:[NSDictionary class]]) {
            for (id k in parsed) {
                id v = parsed[k];
                if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]]) {
                    // Values flow into directory creation under the library
                    // root; re-sanitize on load (same as the prompt path) so
                    // a tampered stored entry cannot escape it.
                    NSString *inner = [v stringByTrimmingCharactersInSet:
                                       [NSCharacterSet characterSetWithCharactersInString:@"[]"]];
                    inner = [JLTidalLibraryLayout sanitizeComponent:inner];
                    if (inner.length > 0) {
                        _genreMap[k] = [NSString stringWithFormat:@"[%@]", inner];
                    }
                }
            }
        }
    }
}

- (void)persistGenreMap {
    NSData *data = [NSJSONSerialization dataWithJSONObject:_genreMap options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (json) tidal::TidalConfig::setGenreMapJSON(std::string(json.UTF8String));
}

#pragma mark - Tags

// ffmpeg metadata keys. ffmpeg writes "album_artist" as ALBUMARTIST in a
// FLAC's Vorbis comments (and as aART in an .m4a); other keys go in as given.
- (NSDictionary<NSString *, NSString *> *)tagsForTrack:(JLTidalTrack *)track album:(JLTidalSaveAlbum *)album {
    NSMutableDictionary<NSString *, NSString *> *tags = [NSMutableDictionary dictionary];
    if (track.title.length) tags[@"title"] = track.displayTitle;
    if (track.artist.length) tags[@"artist"] = track.artist;
    // Album, album artist and date from the album lookup, the same for every
    // track of the album.
    tags[@"album"] = album.title;
    tags[@"album_artist"] = album.artist;
    if (track.trackNumber > 0) {
        tags[@"track"] = track.totalTracks > 0
            ? [NSString stringWithFormat:@"%ld/%ld", (long)track.trackNumber, (long)track.totalTracks]
            : [NSString stringWithFormat:@"%ld", (long)track.trackNumber];
    }
    if (track.discNumber > 0) {
        tags[@"disc"] = [NSString stringWithFormat:@"%ld", (long)track.discNumber];
    }
    NSDate *date = album.releaseDate ?: track.releaseDate;
    if (date) {
        static NSDateFormatter *fmt;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            fmt = [[NSDateFormatter alloc] init];
            fmt.dateFormat = @"yyyy-MM-dd";
            fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        });
        tags[@"date"] = [fmt stringFromDate:date];
    }
    if (track.isrc.length) tags[@"isrc"] = track.isrc;
    if (track.bpm > 0) tags[@"bpm"] = [NSString stringWithFormat:@"%lld", llround(track.bpm)];
    if (track.copyright.length) tags[@"copyright"] = track.copyright;
    // Lets Pull and Push recognise the saved file as this TIDAL track (see
    // JLTidalDownloadLink trackIDForPath:tagValue:). It survives intake's
    // byte copy into the library. FLAC only: the mp4 muxer drops it.
    if (track.trackID.length) tags[@"TIDAL_TRACK_ID"] = track.trackID;
    // For intake: the release this file belongs to, and where it came from.
    // An .m4a gets both through foobar2000 too (writeIDTagsToFile:).
    tags[JLTidalTagAlbumID] = album.albumID;
    tags[JLTidalTagSource] = JLTidalTagSourceValue;
    return tags;
}

#pragma mark - ffmpeg

- (NSString *)ffmpegPath {
    if (_ffmpegProbed) return _ffmpegPath;
    _ffmpegProbed = YES;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *candidate in @[@"/opt/homebrew/bin/ffmpeg",
                                  @"/usr/local/bin/ffmpeg",
                                  @"/usr/bin/ffmpeg"]) {
        if ([fm isExecutableFileAtPath:candidate]) {
            _ffmpegPath = candidate;
            break;
        }
    }
    return _ffmpegPath;
}

// Writes audio data to a temp file and stream-copies it (with tags) to
// `output` (a ".part" name) via ffmpeg. A Cancel or quit terminates ffmpeg.
// On anything but OK, `output` is left absent.
- (RemuxResult)remuxData:(NSData *)audio
          inputExtension:(NSString *)inputExt
                  output:(NSString *)output
                metadata:(NSDictionary<NSString *, NSString *> *)metadata
                  ffmpeg:(NSString *)ffmpeg
                     seq:(uint64_t)seq {
    NSFileManager *fm = [NSFileManager defaultManager];
    // A stale part file from an earlier interrupted run never survives.
    [fm removeItemAtPath:output error:nil];

    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"jl-tidal-save-%@.%@",
                      [NSUUID UUID].UUIDString, inputExt]];
    if (![audio writeToFile:tmp options:NSDataWritingAtomic error:nil]) return RemuxResult::Failed;

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:ffmpeg];
    task.arguments = [JLTidalLibraryLayout ffmpegArgumentsForInput:tmp
                                                            output:output
                                                          metadata:metadata];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    NSPipe *stderrPipe = [NSPipe pipe];
    task.standardError = stderrPipe;
    dispatch_semaphore_t exited = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask *finished) {
        (void)finished;
        dispatch_semaphore_signal(exited);
    };

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        saverError([NSString stringWithFormat:@"ffmpeg launch failed: %@", err.localizedDescription]);
        [fm removeItemAtPath:tmp error:nil];
        return RemuxResult::Failed;
    }

    // stderr is drained off this thread so a chatty ffmpeg cannot block on
    // a full pipe while this loop watches for a Cancel.
    __block NSData *stderrData = nil;
    dispatch_semaphore_t stderrDone = dispatch_semaphore_create(0);
    NSFileHandle *stderrHandle = stderrPipe.fileHandleForReading;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        stderrData = [stderrHandle readDataToEndOfFile];
        dispatch_semaphore_signal(stderrDone);
    });

    BOOL interrupted = NO;
    while (dispatch_semaphore_wait(exited, dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC)) != 0) {
        if ([self shouldStopBatch:seq]) {
            interrupted = YES;
            [task terminate];
            if (dispatch_semaphore_wait(exited, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) != 0) {
                kill(task.processIdentifier, SIGKILL);
                dispatch_semaphore_wait(exited, DISPATCH_TIME_FOREVER);
            }
            break;
        }
    }
    dispatch_semaphore_wait(stderrDone, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    [fm removeItemAtPath:tmp error:nil];

    if (interrupted) {
        [fm removeItemAtPath:output error:nil];
        saverLog(@"ffmpeg stopped (cancelled)");
        return RemuxResult::Interrupted;
    }
    if (task.terminationReason != NSTaskTerminationReasonExit || task.terminationStatus != 0) {
        NSData *errBytes = stderrData ?: [NSData data];
        NSString *log = [[NSString alloc] initWithData:errBytes encoding:NSUTF8StringEncoding] ?: @"";
        NSString *tail = log.length > 500 ? [log substringFromIndex:log.length - 500] : log;
        saverError([NSString stringWithFormat:@"ffmpeg exit %d: %@", task.terminationStatus, tail]);
        [fm removeItemAtPath:output error:nil];
        return RemuxResult::Failed;
    }
    return RemuxResult::OK;
}

#pragma mark - Cover art

- (void)ensureCoverInAlbumDir:(NSString *)albumDir track:(JLTidalTrack *)track seq:(uint64_t)seq {
    NSString *coverPath = [albumDir stringByAppendingPathComponent:@"cover.jpg"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:coverPath]) return;
    if (!track.albumArtURL) return;

    // Try the 1280px rendition first, fall back to the model's 640px URL
    NSURL *bigURL = [NSURL URLWithString:
                     [track.albumArtURL.absoluteString
                      stringByReplacingOccurrencesOfString:@"640x640" withString:@"1280x1280"]];
    NSData *img = bigURL ? [self downloadURL:bigURL seq:seq] : nil;
    if (img.length == 0 && ![self shouldStopBatch:seq]) img = [self downloadURL:track.albumArtURL seq:seq];
    if (img.length > 0) {
        [img writeToFile:coverPath options:NSDataWritingAtomic error:nil];
    }
}

#pragma mark - Synchronous helpers (worker queue only)

- (JLTidalTrack *)fetchMetadataForTrackID:(NSString *)trackID {
    __block JLTidalTrack *result = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[JLTidalStreamResolver shared] getMetadataForTrackID:trackID
                                               completion:^(JLTidalTrack *track, NSError *error) {
        result = track;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    return result;
}

// The album `albumID`, looked up once per batch: `cache` keeps each answer,
// a failure as NSNull, so the album's other tracks fail at once instead of
// each waiting out the retries again. nil on failure, Cancel or quit; a
// Cancel or quit is not cached. The request itself retries (HTTP policy).
- (JLTidalAlbum *)albumForID:(NSString *)albumID
                       cache:(NSMutableDictionary<NSString *, id> *)cache
                         seq:(uint64_t)seq {
    id cached = cache[albumID];
    if (cached) return [cached isKindOfClass:[JLTidalAlbum class]] ? cached : nil;
    if ([self shouldStopBatch:seq]) return nil;

    // Written once by the completion, read only after its signal.
    __block JLTidalAlbum *album = nil;
    __block NSString *failure = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[JLTidalAPI shared] getAlbumForAlbumID:albumID completion:^(JLTidalAlbum *result, NSError *error) {
        album = result;
        failure = error.localizedDescription;
        dispatch_semaphore_signal(done);
    }];
    const int kTicksPerSecond = 5;
    int ticks = 0;
    while (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / kTicksPerSecond)) != 0) {
        if ([self shouldStopBatch:seq]) return nil;
        if (++ticks >= 60 * kTicksPerSecond) {
            saverError([NSString stringWithFormat:@"album %@ lookup did not finish within 60 s", albumID]);
            cache[albumID] = [NSNull null];
            return nil;
        }
    }
    if (!album) {
        saverError([NSString stringWithFormat:@"album %@ lookup failed: %@", albumID, failure ?: @"no album"]);
        cache[albumID] = [NSNull null];
        return nil;
    }
    cache[albumID] = album;
    return album;
}

- (JLTidalPlaybackInfo *)resolveStreamForTrackID:(NSString *)trackID
                                          quality:(JLTidalQuality)quality
                                       hasQuality:(BOOL)hasQuality {
    __block JLTidalPlaybackInfo *result = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    void (^done)(JLTidalPlaybackInfo *, NSError *) = ^(JLTidalPlaybackInfo *info, NSError *error) {
        result = info;
        dispatch_semaphore_signal(sem);
    };
    // Export at the tier the playlist entry pins, so the saved file matches
    // what the entry plays.
    if (hasQuality) {
        [[JLTidalStreamResolver shared] resolveStreamForTrackID:trackID quality:quality completion:done];
    } else {
        [[JLTidalStreamResolver shared] resolveStreamForTrackID:trackID completion:done];
    }
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC));
    return result;
}

// Stops early (returns nil) on a Cancel or quit.
- (NSData *)downloadURL:(NSURL *)url seq:(uint64_t)seq {
    // Dedicated session with explicit timeouts. sharedSession's 7-day
    // resource timeout would let a stalled CDN transfer hold the serial
    // saver queue until the 300 s outer limit expires per file.
    static NSURLSession *session = nil;
    static dispatch_once_t sessionOnce;
    dispatch_once(&sessionOnce, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 60;
        cfg.timeoutIntervalForResource = 240;
        session = [NSURLSession sessionWithConfiguration:cfg];
    });

    __block NSData *result = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [session dataTaskWithURL:url
                                        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        if (!error && status >= 200 && status < 300) result = data;
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    const int kTicksPerSecond = 5;
    int ticks = 0;
    while (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / kTicksPerSecond)) != 0) {
        if ([self shouldStopBatch:seq] || ++ticks >= 300 * kTicksPerSecond) {
            [task cancel];
            dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
            return nil;
        }
    }
    return result;
}

@end
