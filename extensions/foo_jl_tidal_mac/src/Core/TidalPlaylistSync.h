//
//  TidalPlaylistSync.h
//  foo_jl_tidal_mac
//
//  Bidirectional playlist sync between Tidal and foobar2000.
//  Uses Playlist Organizer's delimiter convention for folder hierarchy.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class JLTidalPlaylist;
@class JLTidalPlaylistFolder;
@class JLTidalTrack;

/// Delimiter matching Playlist Organizer's kPathSeparator
static NSString * const kTidalSyncDelimiter = @" \u00BB ";

/// Root prefix for all Tidal-synced playlists
static NSString * const kTidalSyncPrefix = @"TIDAL";

/// Special folder names
static NSString * const kTidalSyncFavoriteTracks = @"Favorite Tracks";
static NSString * const kTidalSyncFavoriteAlbums = @"Favorite Albums";

/// Status report entry for a single playlist change
@interface JLTidalSyncChange : NSObject
typedef NS_ENUM(NSInteger, JLTidalSyncChangeType) {
    JLTidalSyncChangeTypeCreate,      // New playlist
    JLTidalSyncChangeTypeUpdate,      // Track list changed
    JLTidalSyncChangeTypeDelete,      // Playlist removed
    JLTidalSyncChangeTypeUnchanged,   // No changes needed
    JLTidalSyncChangeTypeRename,      // Moved or renamed on TIDAL: the local
                                      // playlist previousName is renamed in place
    JLTidalSyncChangeTypeUnlink,      // Gone from TIDAL, but the user renamed the
                                      // local playlist: it stays, no longer synced
    JLTidalSyncChangeTypeSkip,        // Left alone, see skipReason
};
typedef NS_ENUM(NSInteger, JLTidalSyncSkipReason) {
    JLTidalSyncSkipReasonNone,
    JLTidalSyncSkipReasonUnclearName,   // several playlists have the name
    JLTidalSyncSkipReasonEmptyOnTidal,  // Pull would empty the local playlist
    JLTidalSyncSkipReasonSameTracks,    // a Create, but an unlinked playlist on
                                        // the other side has the same tracks
    JLTidalSyncSkipReasonSameTitle,     // Push: TIDAL has an unlinked one with the title
    JLTidalSyncSkipReasonNoLongerSynced,  // Push: gone from TIDAL, kept here
};
@property (nonatomic, readonly) JLTidalSyncChangeType changeType;
/// The playlist's name after the change (the new name for a Rename).
@property (nonatomic, copy, readonly) NSString *playlistName;
/// Rename only: the local name before the change.
@property (nonatomic, copy, readonly, nullable) NSString *previousName;
/// Track-set differences. An Update or Rename that replaces the tracks also
/// counts the local rows that are no TIDAL track as removed, because they go
/// with the rest. For a Rename both are 0 when the tracks already
/// match, which makes it a pure rename with no clear and re-add.
@property (nonatomic, readonly) NSInteger tracksAdded;
@property (nonatomic, readonly) NSInteger tracksRemoved;
@property (nonatomic, copy, readonly, nullable) NSString *tidalUUID;
/// GUID of the local playlist the change was planned for. Applying it acts on
/// that playlist or on none. nil for a Pull's Create and on hosts without
/// playlist GUIDs, where the name identifies the playlist.
@property (nonatomic, copy, nullable) NSString *playlistGUID;
@property (nonatomic, readonly) JLTidalSyncSkipReason skipReason;
/// The reason in words, for the preview and the log.
@property (nonatomic, copy, readonly) NSString *skipDescription;

- (instancetype)initWithType:(JLTidalSyncChangeType)type
                        name:(NSString *)name
                 tracksAdded:(NSInteger)added
               tracksRemoved:(NSInteger)removed
                   tidalUUID:(nullable NSString *)uuid;

/// A Rename from previousName to name.
- (instancetype)initRenameFromName:(NSString *)previousName
                            toName:(NSString *)name
                       tracksAdded:(NSInteger)added
                     tracksRemoved:(NSInteger)removed
                         tidalUUID:(nullable NSString *)uuid;

- (instancetype)initSkipWithReason:(JLTidalSyncSkipReason)reason
                              name:(NSString *)name
                         tidalUUID:(nullable NSString *)uuid;
@end

/// Status report for a sync operation
@interface JLTidalSyncReport : NSObject
@property (nonatomic, strong, readonly) NSArray<JLTidalSyncChange *> *changes;
@property (nonatomic, readonly) NSInteger totalCreated;
@property (nonatomic, readonly) NSInteger totalRenamed;
@property (nonatomic, readonly) NSInteger totalUpdated;
@property (nonatomic, readonly) NSInteger totalDeleted;
@property (nonatomic, readonly) NSInteger totalUnlinked;
@property (nonatomic, readonly) NSInteger totalSkipped;
@property (nonatomic, readonly) NSInteger totalUnchanged;
/// Playlists and favorites lists TIDAL's answer could not be read for. They are
/// not among the changes, or were not compared.
@property (nonatomic, readonly) NSInteger unreadCount;

- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes;
- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes unreadCount:(NSInteger)unreadCount;
- (NSString *)summary;
/// What to say when there is nothing to apply: `message`, and what was skipped
/// or could not be read.
- (NSString *)messageForNoChanges:(NSString *)message;
@end

/// Completion handler for sync preview (before confirmation)
typedef void (^JLTidalSyncPreviewCompletion)(JLTidalSyncReport * _Nullable report, NSError * _Nullable error);

/// Playlist sync engine
@interface JLTidalPlaylistSync : NSObject

+ (instancetype)shared;

/// Preview what would change when pulling from Tidal (does not apply changes)
- (void)previewPullFromTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion;

/// Apply a previously previewed pull operation
- (void)applyPullWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

/// Preview what would change when pushing to Tidal (does not apply changes)
- (void)previewPushToTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion;

/// Apply a previously previewed push operation
- (void)applyPushWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

/// Build the foobar playlist name from Tidal playlist + folder path
- (NSString *)foobarNameForPlaylist:(JLTidalPlaylist *)playlist
                         folderPath:(nullable NSString *)folderPath;

/// Extract Tidal playlist title from a foobar name (strips prefix/folders)
- (nullable NSString *)tidalTitleFromFoobarName:(NSString *)foobarName;

/// Check if a foobar playlist name belongs to the TIDAL sync namespace
- (BOOL)isTidalSyncedName:(NSString *)foobarName;

@end

NS_ASSUME_NONNULL_END
