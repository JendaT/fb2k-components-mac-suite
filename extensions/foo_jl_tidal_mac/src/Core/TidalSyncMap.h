//
//  TidalSyncMap.h
//  foo_jl_tidal_mac
//
//  The playlist sync map: which local playlist each TIDAL playlist is synced
//  with, and its file. Foundation-only, so it compiles standalone for unit
//  tests (Tests/SyncPlannerTests.mm). Where the file is and when it is written
//  is up to JLTidalPlaylistSync.
//
//  A local playlist is identified by its GUID. The names stay in the file for
//  older builds, for hosts without playlist GUIDs, and because the name sync
//  gave tells a playlist the user has renamed from one that still follows
//  TIDAL.
//
//  Not thread-safe; JLTidalPlaylistSync confines its map to a queue.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalSyncMap : NSObject <NSCopying>

/// Playlist UUID (or favorites key) -> the name sync last gave the local
/// playlist. A rename by the user doesn't change it.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *uuidToName;
/// The other direction; of two UUIDs with one name, the last one recorded.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *nameToUUID;
/// Playlist UUID -> GUID of the local playlist. No entry until the playlist
/// has been matched by name once; no two UUIDs have the same GUID.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *uuidToGUID;

/// The TIDAL account the entries belong to; nil in files from before it was
/// recorded. Never log it.
@property (nonatomic, copy, readonly, nullable) NSString *userID;
/// The file could not be read and the entries are lost. A Push would create
/// every playlist again on TIDAL, so it waits for a Pull to link them.
@property (nonatomic) BOOL needsPull;

/// Record the account when none is recorded yet.
- (void)takeUserID:(nullable NSString *)userID;

/// Why a sync with this account must not run, as a message for the user, or
/// nil when it may.
- (nullable NSString *)refusalForUserID:(nullable NSString *)userID push:(BOOL)push;

/// UUID -> given name for every entry of the map. Usually uuidToName; a UUID
/// that only nameToUUID knows counts when exactly one name leads to it.
+ (NSDictionary<NSString *, NSString *> *)namesForUUIDToName:(NSDictionary<NSString *, NSString *> *)uuidToName
                                                  nameToUUID:(NSDictionary<NSString *, NSString *> *)nameToUUID;

/// The GUID text used in the map (upper case, no braces), or nil when `value`
/// is not a GUID or is the null GUID.
+ (nullable NSString *)playlistGUIDFromValue:(nullable id)value;

/// Record a playlist sync has created, renamed or linked. Another UUID that
/// had the same playlist loses its entry: a playlist is synced with one TIDAL
/// playlist. nil `guid` on a host without playlist GUIDs.
- (void)setName:(NSString *)name
   playlistGUID:(nullable NSString *)guid
        forUUID:(NSString *)uuid;

/// Add GUIDs found by name (see JLTidalSyncPlanner). An entry that has one
/// keeps it. A UUID without an entry gets one with its name in `names`.
/// Returns whether anything was added.
- (BOOL)adoptPlaylistGUIDs:(NSDictionary<NSString *, NSString *> *)guidByUUID
                     names:(NSDictionary<NSString *, NSString *> *)names;

- (void)removeUUID:(NSString *)uuid;

/// GUIDs of playlists that were synced, lost their TIDAL playlist and stayed.
/// Push doesn't create them on TIDAL again. Linking one ends that.
@property (nonatomic, copy, readonly) NSSet<NSString *> *keptGUIDs;

/// Remove the entry and keep its playlist's GUID among keptGUIDs.
- (void)unlinkUUID:(NSString *)uuid;

/// File contents. Older builds read the two name dictionaries and ignore the
/// GUIDs.
- (nullable NSData *)archivedDataWithError:(NSError **)error;

/// nil when the data can't be read or holds no sync map. Values of the wrong kind, GUIDs of
/// unknown UUIDs and a GUID claimed by two UUIDs are left out; such an entry
/// goes by name again.
+ (nullable instancetype)mapWithArchivedData:(NSData *)data error:(NSError **)error;

/// The map in the file, or an empty one when there is no file. A file that
/// can't be read is renamed to "<name>.unreadable-<date>" beside it, `message`
/// says so for the log, and the empty map has needsPull set; when it can't be
/// renamed either, the map is never written over it.
+ (instancetype)mapFromFile:(NSString *)path date:(NSDate *)date message:(NSString * _Nullable * _Nullable)message;

- (BOOL)writeToFile:(NSString *)path error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
