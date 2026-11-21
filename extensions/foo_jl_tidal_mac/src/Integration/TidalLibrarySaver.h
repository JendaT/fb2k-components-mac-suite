//
//  TidalLibrarySaver.h
//  foo_jl_tidal_mac
//
//  Personal library export: downloads selected tidal:// tracks and files
//  them into the music.hq layout under the configured library root
//  (Preferences > Library), into a folder the user picks, or into intake's
//  income folder. Runs on a serial background queue; progress and a final
//  summary go to the foobar2000 console.
//
//  Per track: metadata fetch -> album lookup (once per album per batch;
//  folder names, ALBUMARTIST, album and date follow the album, never the
//  track artist, and a track whose album cannot be looked up fails) ->
//  (library layout only) genre-collection resolution (existing artist
//  folder on disk > remembered choice > one-time prompt) -> stream download
//  (DASH blobs come from JLTidalDashCache, so an already-prefetched track is
//  not re-downloaded) -> ffmpeg stream-copy remux to .flac with tags ->
//  cover.jpg. Without ffmpeg the raw container is saved untagged. An .m4a
//  (AAC tiers) then gets TIDAL_TRACK_ID, ISRC, the album artist and the
//  album id and source tags through foobar2000's tag writer, since ffmpeg's
//  mp4 muxer drops the custom ones, before its playlist rows swap.
//
//  Every file is written under a hidden ".<name>.part.<ext>" name in its
//  target folder and renamed only once complete, so nothing that watches or
//  scans the folder sees a half-written file.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JLTidalSaveTarget) {
    /// The music.hq layout under the configured library root.
    JLTidalSaveTargetLibrary = 0,
    /// A folder the user picked: one "Artist [YYYY] Title" folder per album.
    JLTidalSaveTargetFolder = 1,
    /// Intake's income folder, laid out like Folder; playlist entries swap.
    JLTidalSaveTargetIntake = 2,
};

/// Where the saved files go back into a playlist: captured on the main
/// thread when the command is chosen. Rows are matched by path when each
/// file is ready, never by index, since the playlist may change meanwhile.
@interface JLTidalSwapContext : NSObject
/// The playlist's foobar2000 GUID, 16 bytes.
@property (nonatomic, copy) NSData *playlistGUID;
/// Save key ("<id>" or "<id>|<QUALITY>") -> every exact playlist path of
/// that track that was selected and is in the playlist.
@property (nonatomic, copy) NSDictionary<NSString *, NSSet<NSString *> *> *pathsByKey;
@end

@interface JLTidalSaveOptions : NSObject
@property (nonatomic) JLTidalSaveTarget target;
/// Folder target only: every track straight into the folder as
/// "NN - Artist - Title.ext" (NN = position in the batch), no album folders
/// and no cover.jpg. Library and Intake keep album folders, which intake
/// needs to tell albums apart.
@property (nonatomic) BOOL flat;
/// Replace each saved track's playlist rows with the saved file. nil: none.
@property (nonatomic, strong, nullable) JLTidalSwapContext *swap;
@end

typedef NS_ENUM(NSInteger, JLTidalSaveOutcome) {
    JLTidalSaveOutcomeSaved = 0,
    JLTidalSaveOutcomeSkipped = 1,    // e.g. the file exists
    JLTidalSaveOutcomeFailed = 2,
    JLTidalSaveOutcomeCancelled = 3,  // Cancel or quit
};

/// Progress of the saver, delivered on the main thread in the order it
/// happens (fb2k::inMainThread is FIFO, and the swaps of a batch go the
/// same way, so a batch's end arrives after its swaps). Batches are
/// identified by a number unique for the session.
@protocol JLTidalSaverObserver <NSObject>
@optional
/// A batch was queued; it runs after the ones before it.
- (void)saverDidQueueBatch:(NSUInteger)batchID trackCount:(NSUInteger)count;
/// The batch started saving into `destination`.
- (void)saverDidStartBatch:(NSUInteger)batchID destination:(NSString *)destination;
/// The current track, by position in its batch. Sent again once the name
/// is known ("Track <id>" first, then "Artist - Title").
- (void)saverBatch:(NSUInteger)batchID didStartTrack:(NSUInteger)index name:(NSString *)name;
- (void)saverBatch:(NSUInteger)batchID
       didEndTrack:(NSUInteger)index
              name:(NSString *)name
           outcome:(JLTidalSaveOutcome)outcome
            reason:(nullable NSString *)reason;
/// Every queued batch ends exactly once. `unprocessed` tracks never
/// started: dropped by a Cancel (outcome Cancelled), or the batch could not
/// run at all (outcome Failed, `reason` says why).
- (void)saverDidEndBatch:(NSUInteger)batchID
             unprocessed:(NSUInteger)unprocessed
                 outcome:(JLTidalSaveOutcome)outcome
                  reason:(nullable NSString *)reason;
@end

@interface JLTidalLibrarySaver : NSObject

+ (instancetype)shared;

/// Main thread. Observers are held weakly.
- (void)addObserver:(id<JLTidalSaverObserver>)observer;
- (void)removeObserver:(id<JLTidalSaverObserver>)observer;

/// Queue the given track IDs for export. Returns immediately; work happens
/// on a serial background queue. Safe to call repeatedly — batches append.
/// Entries are "<trackID>" or "<trackID>|<QUALITY>" (a pinned entry).
/// `folder` is the destination for the Folder and Intake targets and is
/// ignored for Library, which reads the configured root.
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs
            toFolder:(nullable NSString *)folder
             options:(JLTidalSaveOptions *)options;

/// Library target.
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs;

/// Folder target: each album lands in `folder/Artist [YYYY] Title/`, with
/// no genre collection or artist level and no genre prompt. Needs no
/// library root.
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs toFolder:(NSString *)folder;

/// Cancels the running batch after its current step and drops every batch
/// queued so far. A batch queued afterwards runs normally.
- (void)cancelAll;

/// Abandon queued/remaining work for good (called on component quit).
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
