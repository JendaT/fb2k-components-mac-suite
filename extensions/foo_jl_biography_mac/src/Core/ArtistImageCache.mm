//
//  ArtistImageCache.mm
//  foo_jl_biography_mac
//
//  core's cache of pictures with the Mac's images
//

#import "ArtistImageCache.h"
#import "BiographyServices.h"
#import "Bridge.h"
#import "../API/BiographyAPIConstants.h"
#include "Services.h"
#include "biography/ImageCache.h"
#import <CoreServices/CoreServices.h>
#import <ImageIO/ImageIO.h>

using jl::Bytes, jl::ByteView, jl::biography::ImageCache, jl::biography::PictureRef, jl::biography::PictureSize;

namespace {
struct MacPicture final : jl::biography::Picture {
    explicit MacPicture(NSImage *i) : image(i) { size = jl::size(i.size); }
    NSImage *const image;
};

PictureRef pictureOf(NSImage *image) { return image ? PictureRef(std::make_shared<MacPicture>(image)) : PictureRef(); }
NSImage *imageOf(const PictureRef &picture) { return picture ? static_cast<const MacPicture &>(*picture).image : nil; }
NSData *dataOf(ByteView file) { return [NSData dataWithBytes:file.data() length:file.size()]; }

struct MacPictureCodec final : jl::biography::PictureCodec {
    PictureRef open(ByteView file) override {
        @autoreleasepool { return pictureOf([[NSImage alloc] initWithData:dataOf(file)]); }
    }

    PictureRef decode(ByteView file, int longestEdge) override {
        @autoreleasepool {
            CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)dataOf(file), NULL);
            if (!source) return nullptr;
            NSDictionary *options = @{
                (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(longestEdge),
                (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES
            };
            CGImageRef cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
            CFRelease(source);
            if (!cgImage) return nullptr;
            NSImage *image = [[NSImage alloc] initWithCGImage:cgImage size:NSZeroSize];
            CGImageRelease(cgImage);
            return pictureOf(image);
        }
    }

    Bytes png(const jl::biography::Picture &picture) override {
        @autoreleasepool {
            CGImageRef cgImage = [static_cast<const MacPicture &>(picture).image CGImageForProposedRect:NULL context:nil hints:nil];
            if (!cgImage) return {};
            NSMutableData *file = [NSMutableData data];
            CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)file, kUTTypePNG, 1, NULL);
            if (!destination) return {};
            CGImageDestinationAddImage(destination, cgImage, NULL);
            const bool written = CGImageDestinationFinalize(destination);
            CFRelease(destination);
            return written ? jl::bytes(file) : Bytes();
        }
    }
};

PictureSize toCore(ArtistImageCacheSize size) { return size == ArtistImageCacheSizeThumbnail ? PictureSize::Thumbnail : PictureSize::Full; }
}

@implementation ArtistImageCache {
    std::unique_ptr<ImageCache> _core;
}

+ (instancetype)shared {
    static ArtistImageCache *instance = [[ArtistImageCache alloc] init];
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const jl::Services &s = jl::biography::services();
        _core = std::make_unique<ImageCache>(jl::biography::cacheFolder("images"), std::make_shared<MacPictureCodec>(),
                                             jl::makeHttpClient({.userAgent = jl::str(kBiographyUserAgent), .cookies = true, .diskCache = true}),
                                             s.files, s.executor, s.log);
    }
    return self;
}

- (nullable NSImage *)cachedImageForURL:(NSURL *)url size:(ArtistImageCacheSize)size {
    return imageOf(_core->find(jl::str(url.absoluteString), toCore(size)));
}

- (void)loadImageFromURL:(NSURL *)url
                    size:(ArtistImageCacheSize)size
              completion:(void (^)(NSImage * _Nullable image))completion {
    void (^done)(NSImage *) = [completion copy];
    _core->load(jl::str(url.absoluteString), toCore(size), [done](const PictureRef &picture) { done(imageOf(picture)); });
}

- (void)prefetchImages:(NSArray<NSURL *> *)urls size:(ArtistImageCacheSize)size {
    std::vector<std::string> all;
    for (NSURL *url in urls) all.push_back(jl::str(url.absoluteString));
    _core->loadAhead(all, toCore(size));
}

@end
