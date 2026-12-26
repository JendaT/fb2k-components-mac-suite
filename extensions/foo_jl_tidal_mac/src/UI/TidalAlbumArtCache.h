//
//  TidalAlbumArtCache.h
//  foo_jl_tidal_mac
//
//  Pictures for the browser's rows, from TIDAL's image server
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "tidal/BrowserState.h"

NS_ASSUME_NONNULL_BEGIN

/// tidal/ArtLoader.h with NSImage. Any thread.
@interface JLTidalAlbumArtCache : NSObject

+ (instancetype)shared;

/// The nearest size that TIDAL has. `completion` runs on the main thread, never
/// inside the call, with nil when there is no picture; it never runs for one
/// that could not be had earlier in this run.
- (void)loadImageForCoverID:(NSString *)coverID
                       size:(NSInteger)size
                       kind:(jl::tidal::ArtKind)kind
                 completion:(void (^)(NSImage *_Nullable image))completion;

/// What a load with the same arguments has got; nil if it isn't there yet.
- (nullable NSImage *)cachedImageForCoverID:(NSString *)coverID size:(NSInteger)size kind:(jl::tidal::ArtKind)kind;

@end

NS_ASSUME_NONNULL_END
