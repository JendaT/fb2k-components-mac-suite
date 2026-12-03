#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^AlbumArtCompletion)(NSImage * _Nullable image);

@interface AlbumArtCache : NSObject

+ (instancetype)sharedCache;

/// Returns the cached image immediately, or nil while loading asynchronously (or when there is
/// no completion). The cache keeps ONE completion per owner and cover (a repeated request, such
/// as a redraw, replaces the earlier one) and holds the owner weakly. The completion must not
/// capture the owner strongly.
- (nullable NSImage *)imageForPath:(NSString *)path
                              size:(CGFloat)thumbnailSize
                             owner:(id)owner
                        completion:(nullable AlbumArtCompletion)completion;

- (void)clearCache;

/// Placeholder image drawn when art is loading or missing.
+ (NSImage *)placeholderImageOfSize:(CGFloat)size;

@end

NS_ASSUME_NONNULL_END
