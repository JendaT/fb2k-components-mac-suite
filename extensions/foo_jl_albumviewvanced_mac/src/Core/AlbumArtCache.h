#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^AlbumArtCompletion)(NSImage * _Nullable image);

@interface AlbumArtCache : NSObject

+ (instancetype)sharedCache;

/// Returns cached image immediately, or nil while loading asynchronously.
- (nullable NSImage *)imageForPath:(NSString *)path
                              size:(CGFloat)thumbnailSize
                        completion:(nullable AlbumArtCompletion)completion;

/// Same, for a requester that may ask again at every draw: the cache keeps ONE completion per
/// owner and cover (a repeated request replaces the earlier one) and holds the owner weakly.
/// The completion must not capture the owner strongly.
- (nullable NSImage *)imageForPath:(NSString *)path
                              size:(CGFloat)thumbnailSize
                             owner:(id)owner
                        completion:(nullable AlbumArtCompletion)completion;

- (void)clearCache;

/// Placeholder image drawn when art is loading or missing.
+ (NSImage *)placeholderImageOfSize:(CGFloat)size;

@end

NS_ASSUME_NONNULL_END
