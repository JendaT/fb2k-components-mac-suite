//
//  TidalAlbumTrackStore.h
//  foo_jl_tidal_mac
//
//  tidal/AlbumTrackStore.h for Objective-C, where the methods are explained
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/TidalModels.h"

NS_ASSUME_NONNULL_BEGIN

/// Any thread; the main thread may wait here.
@interface JLTidalAlbumTrackStore : NSObject

+ (instancetype)shared;

- (void)setTracks:(NSArray<JLTidalTrack *> *)tracks forAlbumID:(NSString *)albumID;
- (void)prefetchAlbumID:(NSString *)albumID;
- (nullable NSArray<JLTidalTrack *> *)cachedTracksForAlbumID:(NSString *)albumID;
- (NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *)waitForAlbumIDs:(NSArray<NSString *> *)albumIDs
                                                                 timeout:(NSTimeInterval)timeout;

@end

NS_ASSUME_NONNULL_END
