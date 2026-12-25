//
//  ArtistImageCache.h
//  foo_jl_biography_mac
//
//  core's cache of pictures with the Mac's images
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ArtistImageCacheSize) {
    ArtistImageCacheSizeThumbnail,                                 // for the gallery's strip
    ArtistImageCacheSizeFull                                       // for the lightbox
};

@interface ArtistImageCache : NSObject

+ (instancetype)shared;

/// In memory, or from the disk now.
- (nullable NSImage *)cachedImageForURL:(NSURL *)url size:(ArtistImageCacheSize)size;

/// The same, or from the network. completion is called on the main thread, after this returns, with nil if there is none.
- (void)loadImageFromURL:(NSURL *)url
                    size:(ArtistImageCacheSize)size
              completion:(void (^)(NSImage * _Nullable image))completion;

- (void)prefetchImages:(NSArray<NSURL *> *)urls size:(ArtistImageCacheSize)size;

@end

NS_ASSUME_NONNULL_END
