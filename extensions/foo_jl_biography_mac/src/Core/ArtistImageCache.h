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

typedef NS_ENUM(NSInteger, ArtistImageOutcome) {
    ArtistImageOutcomeThere,
    ArtistImageOutcomeNoPicture,                                   // there is none at this address
    ArtistImageOutcomeFailed                                       // another time there may be
};

@interface ArtistImageCache : NSObject

+ (instancetype)shared;

/// In memory, or from the disk now.
- (nullable NSImage *)cachedImageForURL:(NSURL *)url size:(ArtistImageCacheSize)size;

/// The same, or from the network. completion is called on the main thread, after this returns, with nil unless it is There.
- (void)loadImageFromURL:(NSURL *)url
                    size:(ArtistImageCacheSize)size
              completion:(void (^)(NSImage * _Nullable image, ArtistImageOutcome outcome))completion;

- (void)prefetchImages:(NSArray<NSURL *> *)urls size:(ArtistImageCacheSize)size;

@end

NS_ASSUME_NONNULL_END
