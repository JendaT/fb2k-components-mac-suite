//
//  SyncMap.h
//  foo_jl_tidal_mac
//
//  The playlist sync map: which local playlist each TIDAL playlist is synced
//  with, and its file format. Foundation-only, so it compiles standalone for
//  unit tests (Tests/SyncPlannerTests.mm). Reading and writing the file stays
//  in JLTidalPlaylistSync.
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
/// keeps it.
- (void)adoptPlaylistGUIDs:(NSDictionary<NSString *, NSString *> *)guidByUUID;

- (void)removeUUID:(NSString *)uuid;

/// File contents. Older builds read the two name dictionaries and ignore the
/// GUIDs.
- (nullable NSData *)archivedDataWithError:(NSError **)error;

/// nil when the data can't be read. Values of the wrong kind, GUIDs of
/// unknown UUIDs and a GUID claimed by two UUIDs are left out; such an entry
/// goes by name again.
+ (nullable instancetype)mapWithArchivedData:(NSData *)data error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
