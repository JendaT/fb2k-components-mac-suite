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

/// Posted (main thread, coalesced once per runloop turn per playlist) after a playlist's items were
/// added, removed, reordered or replaced and its mosaics dropped. userInfo: @"name" (NSString).
extern NSNotificationName const SVPlaylistMosaicDidChangeNotification;

@interface SVCoverMosaic : NSObject

+ (instancetype)shared;

/// nil image: no art / empty or missing playlist (caller shows a placeholder).
- (void)mosaicForPlaylistNamed:(NSString *)name
                          size:(CGFloat)points
                    completion:(void (^)(NSImage * _Nullable image))completion;

/// Front cover of one track, cached per album when `albumKey` is non-empty (else per track).
/// Newest requests load first. Returns a token for -cancelThumbnailRequest:, or 0 when the
/// completion already ran (cache hit / known miss).
- (NSUInteger)thumbnailForHandle:(metadb_handle_ptr)handle
                        albumKey:(nullable NSString *)albumKey
                            size:(CGFloat)points
                      completion:(void (^)(NSImage * _Nullable image))completion;

/// The caller no longer wants that thumbnail (cell reused / removed); its completion never runs.
/// A key nobody waits for any more is dropped before it loads. 0 / unknown tokens are ignored.
- (void)cancelThumbnailRequest:(NSUInteger)token;

/// Drops cached mosaics for the playlist.
- (void)invalidatePlaylistNamed:(NSString *)name;

/// foobar2000's on_quit: drops queued loads and the playlist callback; later calls return nil.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
