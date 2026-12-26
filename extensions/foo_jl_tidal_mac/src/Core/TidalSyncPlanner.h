//
//  TidalSyncPlanner.h
//  foo_jl_tidal_mac
//
//  The planning functions of tidal/SyncPlanner.h, where they are explained,
//  for Objective-C models. Foundation-only.
//
//  JLTidalPlaylistSync owns the orchestration (playlist_manager access,
//  API calls, dispatch groups) and feeds plain values in.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#import "TidalPlaylistSync.h"
#include "tidal/SyncPlanner.h"

@class JLTidalSyncMap;

NS_ASSUME_NONNULL_BEGIN

/// One local playlist, read from playlist_manager on the main thread.
@interface JLTidalLocalPlaylist : NSObject
@property (nonatomic, readonly) const jl::tidal::LocalPlaylist &core;
@property (nonatomic, readonly) NSUInteger index;
/// nil on hosts without playlist GUIDs.
@property (nonatomic, readonly, nullable) NSString *playlistGUID;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSInteger itemCount;

- (instancetype)initWithIndex:(NSUInteger)index
                 playlistGUID:(nullable NSString *)playlistGUID
                         name:(NSString *)name
                    itemCount:(NSInteger)itemCount NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// What the rows are, read only for the playlists whose tracks are compared:
/// TIDAL track IDs, the number of other rows, and the normalized ISRCs of
/// those that have one, one per row.
- (void)setTrackIDs:(NSSet<NSString *> *)trackIDs
      otherRowCount:(NSInteger)otherRowCount
      otherRowISRCs:(NSArray<NSString *> *)otherRowISRCs;
@end

/// Everything the pull planner reads, captured before planning: remote state
/// from the API, local state from playlist_manager on the main thread, and
/// the sync map from its state queue. See jl::tidal::PullSnapshot.
@interface JLTidalPullSnapshot : NSObject
@property (nonatomic, copy) NSArray<JLTidalPlaylist *> *playlists;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *nameByUUID;
@property (nonatomic, copy) NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *tracksByUUID;
@property (nonatomic, copy) NSSet<NSString *> *failedUUIDs;
@property (nonatomic, copy) NSArray<JLTidalTrack *> *favoriteTracks;
@property (nonatomic) BOOL favoriteTracksFailed;
@property (nonatomic, copy) NSArray<JLTidalAlbum *> *favoriteAlbums;
@property (nonatomic) BOOL favoriteAlbumsFailed;
@property (nonatomic, copy) NSArray<JLTidalLocalPlaylist *> *localPlaylists;
@property (nonatomic, copy, nullable) JLTidalSyncMap *syncMap;
@end

@interface JLTidalSyncPlanner : NSObject

+ (NSDictionary<NSString *, NSString *> *)playlistFolderPathsForTree:(nullable JLTidalFolderTree *)tree;

+ (NSDictionary<NSString *, NSString *> *)wantedNamesForSnapshot:(JLTidalPullSnapshot *)snapshot;

+ (BOOL)linkLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
               wantedNames:(NSDictionary<NSString *, NSString *> *)wantedNames
                     inMap:(JLTidalSyncMap *)map;

+ (NSDictionary<NSString *, NSString *> *)trackIDsByISRCForTracks:(NSArray<JLTidalTrack *> *)tracks;

/// The local playlists of the snapshot whose rows have to be read before
/// pullChangesForSnapshot:.
+ (NSArray<JLTidalLocalPlaylist *> *)localPlaylistsToDiffForSnapshot:(JLTidalPullSnapshot *)snapshot;

+ (NSArray<JLTidalSyncChange *> *)pullChangesForSnapshot:(JLTidalPullSnapshot *)snapshot;

+ (BOOL)isEveryPlaylistOfSnapshot:(JLTidalPullSnapshot *)snapshot
               explainedByChanges:(NSArray<JLTidalSyncChange *> *)changes;

+ (NSInteger)unreadCountForSnapshot:(JLTidalPullSnapshot *)snapshot;

/// `unlinkedTracks`: the tracks of unlinkedPlaylistsOf:..., one list each.
+ (NSArray<JLTidalSyncChange *> *)pushChangesForLocalPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                                       syncMap:(JLTidalSyncMap *)syncMap
                                                tidalPlaylists:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                                unlinkedTracks:(NSArray<NSArray<JLTidalTrack *> *> *)unlinkedTracks;

+ (NSArray<JLTidalPlaylist *> *)unlinkedPlaylistsOf:(NSArray<JLTidalPlaylist *> *)tidalPlaylists
                                     localPlaylists:(NSArray<JLTidalLocalPlaylist *> *)localPlaylists
                                            syncMap:(JLTidalSyncMap *)syncMap;

+ (BOOL)mayReplaceTrackIDs:(NSSet<NSString *> *)currentIDs
             withDelivered:(NSArray<NSString *> *)deliveredIDs
                 requested:(NSArray<NSString *> *)requestedIDs;

+ (NSArray<NSString *> *)trackIDsToAddFromLocalIDs:(NSArray<NSString *> *)localIDs
                                       tidalTracks:(NSArray<JLTidalTrack *> *)tidalTracks;

@end

NS_ASSUME_NONNULL_END
