//
//  TidalSyncMap.h
//  foo_jl_tidal_mac
//
//  The playlist sync map of tidal/SyncMap.h, where its rules are explained,
//  and its file. Foundation-only, so it compiles standalone for unit tests
//  (Tests/SyncFacadeTests.mm). Where the file is and when it is written is up
//  to JLTidalPlaylistSync.
//
//  Not thread-safe; JLTidalPlaylistSync confines its map to a queue.
//

#pragma once

#import <Foundation/Foundation.h>
#include "tidal/SyncMap.h"

NS_ASSUME_NONNULL_BEGIN

@interface JLTidalSyncMap : NSObject <NSCopying>

/// The map itself, to read and to change.
@property (nonatomic, readonly) jl::tidal::SyncMap &core;

@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *uuidToGUID;
@property (nonatomic) BOOL needsPull;

- (void)takeUserID:(nullable NSString *)userID;
- (nullable NSString *)refusalForUserID:(nullable NSString *)userID push:(BOOL)push;

- (void)setName:(NSString *)name
   playlistGUID:(nullable NSString *)guid
        forUUID:(NSString *)uuid;
- (void)removeUUID:(NSString *)uuid;
- (void)unlinkUUID:(NSString *)uuid;

/// File contents.
- (nullable NSData *)archivedDataWithError:(NSError **)error;

/// nil when the data can't be read or holds no sync map.
+ (nullable instancetype)mapWithArchivedData:(NSData *)data error:(NSError **)error;

/// The map in the file, or an empty one when there is no file. A file that
/// can't be read is renamed to "<name>.unreadable-<date>" beside it, `message`
/// says so for the log, and the empty map has needsPull set; when it can't be
/// renamed either, the map is never written over it.
+ (instancetype)mapFromFile:(NSString *)path date:(NSDate *)date message:(NSString * _Nullable * _Nullable)message;

- (BOOL)writeToFile:(NSString *)path error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
