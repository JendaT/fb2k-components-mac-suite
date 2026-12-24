//
//  SyncPlanner.h
//  foo_jl_tidal_mac
//
//  Pure planning logic for bidirectional playlist sync: naming round-trip,
//  folder-hierarchy path building, set-diff change planning, and push
//  decisions. Foundation-only — no fb2k SDK, no network — unit-tested
//  standalone (Tests/SyncPlannerTests.mm).
//
//  JLTidalPlaylistSync owns the orchestration (playlist_manager access,
//  API calls, dispatch groups) and feeds plain values in.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#import "TidalPlaylistSync.h"

@class JLTidalSyncMap;

NS_ASSUME_NONNULL_BEGIN

/// One local playlist, read from playlist_manager on the main thread.
@interface JLTidalLocalPlaylist : NSObject
@property (nonatomic, readonly) NSUInteger index;
/// nil on hosts without playlist GUIDs.
@property (nonatomic, copy, readonly, nullable) NSString *playlistGUID;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, readonly) NSInteger itemCount;
/// TIDAL track IDs, read only for the playlists a Pull diffs.
@property (nonatomic, copy, nullable) NSSet<NSString *> *trackIDs;
/// Rows that are no TIDAL track (read with trackIDs).
@property (nonatomic) NSInteger otherRowCount;

- (instancetype)initWithIndex:(NSUInteger)index
                 playlistGUID:(nullable NSString *)playlistGUID
                         name:(NSString *)name
                    itemCount:(NSInteger)itemCount;
@end

/// Everything the pull planner reads, captured before planning: remote state
/// from the API, local state from playlist_manager on the main thread, and
/// the sync map from its state queue. Plain values only.
@interface JLTidalPullSnapshot : NSObject
/// Every remote playlist, fetched or not.
@property (nonatomic, copy) NSArray<JLTidalPlaylist *> *playlists;
/// Playlist UUID -> local target name ("TIDAL » [folders »] title").
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *nameByUUID;
/// Playlist UUID -> tracks, for successful track fetches only.
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *tracksByUUID;
/// Playlists whose track fetch failed: their remote state is unknown.
@property (nonatomic, copy) NSSet<NSString *> *failedUUIDs;
@property (nonatomic, copy) NSArray<JLTidalTrack *> *favoriteTracks;
@property (nonatomic) BOOL favoriteTracksFailed;
@property (nonatomic, copy) NSArray<JLTidalAlbum *> *favoriteAlbums;
@property (nonatomic) BOOL favoriteAlbumsFailed;
/// Every local playlist, in playlist order.
@property (nonatomic, copy) NSArray<JLTidalLocalPlaylist *> *localPlaylists;
/// The sync map (see JLTidalSyncMap).
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *nameToUUID;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *uuidToName;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *uuidToGUID;
@end

@interface JLTidalSyncPlanner : NSObject

#pragma mark - Naming

/// "TIDAL » [folderPath »] title" (Playlist Organizer delimiter convention)
+ (NSString *)foobarNameForTitle:(NSString *)title
                      folderPath:(nullable NSString *)folderPath;

/// Last delimiter-separated component; nil when not in the TIDAL namespace.
+ (nullable NSString *)tidalTitleFromFoobarName:(NSString *)foobarName;

+ (BOOL)isTidalSyncedName:(NSString *)foobarName;

/// "TIDAL » Favorite Tracks"
+ (NSString *)favoriteTracksName;

/// "TIDAL » Favorite Albums » <albumTitle>"
+ (NSString *)favoriteAlbumNameForTitle:(NSString *)albumTitle;

/// Cache key "__favalbum_<albumID>__" used to tag favorite-album changes.
+ (NSString *)favoriteAlbumKeyForAlbumID:(NSString *)albumID;

+ (BOOL)isFavoriteAlbumKey:(NSString *)uuid;

/// Inverse of favoriteAlbumKeyForAlbumID:.
+ (NSString *)albumIDFromFavoriteAlbumKey:(NSString *)key;

#pragma mark - Folder hierarchy

/// folderID -> delimiter-joined path, walking nested subfolders.
+ (NSDictionary<NSString *, NSString *> *)folderPathsForFolders:
    (NSArray<JLTidalPlaylistFolder *> *)folders;

/// playlist UUID -> folder path, walking nested subfolders.
+ (NSDictionary<NSString *, NSString *> *)playlistFolderPathsForFolders:
        (NSArray<JLTidalPlaylistFolder *> *)folders
                                                            folderPaths:
        (NSDictionary<NSString *, NSString *> *)folderPaths;

#pragma mark - Local playlists of the sync map

/// GUIDs for map entries that have none yet: UUID -> GUID of the one local
/// playlist with the entry's name. No GUID for an entry whose name matches no
/// playlist or several, is shared with another entry without a GUID, or whose
/// playlist already belongs to another entry, nor for a regular playlist under
/// a favorites name; it stays by name.
///
/// `wantedNames` (see wantedNamesForSnapshot:) also links what TIDAL has and
/// the map doesn't: a UUID without an entry gets the one local playlist with
/// the name it would have, when no entry and no other such UUID has that name.
+ (NSDictionary<NSString *, NSString *> *)playlistGUIDsToAdoptFrom:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                        uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                        nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                                                        uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID
                                                       wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames;

/// Playlist UUID or favorites key -> target name, for everything TIDAL has.
+ (NSDictionary<NSString *, NSString *> *)wantedNamesForSnapshot:(JLTidalPullSnapshot *)snapshot;

/// Adopts those GUIDs into the map. An entry whose playlist already has the
/// wanted name, but not the one the map says sync gave it, gets that name as
/// the given one: a Move was made and its save lost. Returns whether the map
/// changed.
+ (BOOL)linkLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
               wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames
                     inMap:(JLTidalSyncMap *)map;

#pragma mark - Pull planning

+ (NSSet<NSString *> *)trackIDSetFromTracks:(NSArray<JLTidalTrack *> *)tracks;

/// Change for one Tidal playlist. foobarTrackIDs is nil when the foobar
/// playlist does not exist (-> Create); otherwise the track-ID sets are
/// diffed (-> Update or Unchanged).
+ (JLTidalSyncChange *)pullChangeForName:(NSString *)foobarName
                                    uuid:(NSString *)uuid
                             tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks
                          foobarTrackIDs:(nullable NSSet<NSString *> *)foobarTrackIDs;

/// Change for the favorites playlist. existingCount is -1 when the foobar
/// playlist does not exist; favorites diff by count only.
+ (JLTidalSyncChange *)favoritesPullChangeForName:(NSString *)name
                                             uuid:(NSString *)uuid
                                       tidalCount:(NSInteger)tidalCount
                                    existingCount:(NSInteger)existingCount;

/// Change for one favorite album (Create when absent, else Unchanged).
+ (JLTidalSyncChange *)favoriteAlbumPullChangeForAlbum:(JLTidalAlbum *)album
                                                exists:(BOOL)exists;

/// Cache key of the favorite tracks in the pull's track cache.
+ (NSString *)favoriteTracksKey;

/// The favorite-tracks name or any favorite-album name.
+ (BOOL)isFavoritesName:(NSString *)foobarName;

/// The local name a remote playlist may have had before: the sync map's name
/// for its UUID when that differs from the target, else the flat legacy name
/// "TIDAL » <title>" (every playlist pulled before folders were read). nil
/// when that is the target itself.
+ (nullable NSString *)moveCandidateForTargetName:(NSString *)targetName
                                            title:(NSString *)title
                                       mappedName:(nullable NSString *)mappedName;

/// The local playlists pullChangesForSnapshot: compares with TIDAL. Their
/// trackIDs have to be read before planning.
+ (NSArray<JLTidalLocalPlaylist *> *)localPlaylistsToDiffForSnapshot:(JLTidalPullSnapshot *)snapshot;

/// The whole pull plan: one change per remote playlist (Create, Rename,
/// Update or Unchanged), the favorites, then Delete or Unlink for map entries
/// TIDAL no longer has.
///
/// An entry with a GUID is that local playlist, whatever its name:
/// - a playlist the user renamed (its name is not the one sync gave) keeps
///   its name and still gets TIDAL's tracks;
/// - one that still has the name sync gave is renamed to the target when no
///   local playlist has that name and no other remote one wants it;
/// - when the GUID is gone the user deleted the playlist: Create, as for any
///   missing playlist. Another playlist with the name is not touched.
///
/// Without a GUID the name decides, among the playlists no other entry owns.
/// A name that fits several local playlists, or that several playlists on
/// TIDAL have in the map or as their target, is Skip: nothing is cleared by
/// guess. A Rename is planned only when all of these hold, otherwise Create,
/// Update or Unchanged:
/// - no local playlist has the target name, and no other remote playlist
///   has the same target;
/// - exactly one local playlist has the move candidate's name;
/// - the sync map maps that name to no UUID or to this one;
/// - no other remote playlist claims that name, as candidate or as target;
/// - it is not a favorites name.
///
/// A Rename's track diff is against the old playlist.
///
/// Delete needs a map entry whose playlist is not on TIDAL and a local
/// playlist that is certainly the entry's: the one with its GUID, or without
/// a GUID the only one with its name, unless a remote playlist (planned, or
/// with a failed track fetch) uses that name. A playlist the user renamed is
/// theirs: Unlink. Local TIDAL names without an entry are left alone.
+ (NSArray<JLTidalSyncChange *> *)pullChangesForSnapshot:(JLTidalPullSnapshot *)snapshot;

#pragma mark - Push planning

/// Playlists outside the TIDAL namespace and the special favorites
/// playlists never push.
+ (BOOL)shouldSkipPushForName:(NSString *)foobarName;

/// Create when the mapping is missing or Tidal no longer has the UUID;
/// otherwise a potential Update (track diff happens at apply time).
+ (JLTidalSyncChange *)pushChangeForName:(NSString *)foobarName
                                    uuid:(nullable NSString *)uuid
                         knownTidalUUIDs:(NSSet<NSString *> *)knownTidalUUIDs
                               itemCount:(NSInteger)itemCount;

/// The whole push plan. A playlist with a map entry goes to its own TIDAL
/// playlist under any name; the favorites' playlists never push, renamed or
/// not. One without an entry whose name belongs to another entry still on
/// TIDAL is left out: it is neither that playlist nor a reason to create a
/// second one there. Skip instead of an Update or Create by guess:
/// - the name fits several local playlists or several entries still on TIDAL;
/// - it would be created, but TIDAL has a playlist with that title which no
///   entry knows. A Pull tells whether they are the same.
+ (NSArray<JLTidalSyncChange *> *)pushChangesForLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                    uuidToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                    nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID
                                                    uuidToGUID:(NSDictionary<NSString *, NSString *> *)uuidToGUID
                                               tidalPlaylists:(NSArray<JLTidalPlaylist *> *)tidalPlaylists;

#pragma mark - Replacing tracks

/// Whether an import may take the place of a playlist's rows: it delivered
/// something, and every requested track the playlist has now.
+ (BOOL)mayReplaceTrackIDs:(NSSet<NSString *> *)currentIDs
             withDelivered:(NSArray<NSString *> *)deliveredIDs
                 requested:(NSArray<NSString *> *)requestedIDs;

#pragma mark - Track diff

/// Local track IDs not yet present on Tidal (order not preserved).
+ (NSArray<NSString *> *)trackIDsToAddFromLocalIDs:(NSArray<NSString *> *)localIDs
                                       tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks;

@end

NS_ASSUME_NONNULL_END
