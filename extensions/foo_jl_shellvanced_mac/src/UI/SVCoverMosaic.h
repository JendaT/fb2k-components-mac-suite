//
//  SVCoverMosaic.h
//  foo_jl_shellvanced_mac
//
//  Album-art loading for the playlist page: 2x2 playlist mosaics and single
//  track thumbnails. Square images, corners not rounded. Objective-C++ only
//  (uses metadb_handle_ptr). Call from the main thread; completions run on main.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@interface SVCoverMosaic : NSObject

+ (instancetype)shared;

/// nil image: no art / empty or missing playlist (caller shows a placeholder).
- (void)mosaicForPlaylistNamed:(NSString *)name
                          size:(CGFloat)points
                    completion:(void (^)(NSImage * _Nullable image))completion;

/// Front cover of one track.
- (void)thumbnailForHandle:(metadb_handle_ptr)handle
                      size:(CGFloat)points
                completion:(void (^)(NSImage * _Nullable image))completion;

/// Drops cached mosaics for the playlist.
- (void)invalidatePlaylistNamed:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
