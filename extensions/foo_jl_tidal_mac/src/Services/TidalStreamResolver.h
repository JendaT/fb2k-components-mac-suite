//
//  TidalStreamResolver.h
//  foo_jl_tidal_mac
//
//  tidal/StreamResolver.h for Objective-C, where the methods are explained
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/TidalModels.h"
#import "../API/TidalConstants.h"

NS_ASSUME_NONNULL_BEGIN

/// Completion handler for stream resolution
typedef void (^JLTidalStreamResolverCompletion)(JLTidalPlaybackInfo * _Nullable info, NSError * _Nullable error);

/// Completion handler for metadata
typedef void (^JLTidalMetadataCompletion)(JLTidalTrack * _Nullable track, NSError * _Nullable error);

/// Any thread. Completions run inside the call or on any thread, never through
/// main, which may be waiting for one.
@interface JLTidalStreamResolver : NSObject

/// Shared resolver instance
+ (instancetype)shared;

- (void)resolveStreamForTrackID:(NSString *)trackID
                     completion:(JLTidalStreamResolverCompletion)completion;

- (void)resolveStreamForTrackID:(NSString *)trackID
                        quality:(JLTidalQuality)quality
                     completion:(JLTidalStreamResolverCompletion)completion;

- (void)invalidateCacheForTrackID:(NSString *)trackID;

- (void)getMetadataForTrackID:(NSString *)trackID
                   completion:(JLTidalMetadataCompletion)completion;

- (void)seedMetadataForTracks:(NSArray<JLTidalTrack *> *)tracks;

- (nullable JLTidalTrack *)cachedTrackForID:(NSString *)trackID;

@end

NS_ASSUME_NONNULL_END
