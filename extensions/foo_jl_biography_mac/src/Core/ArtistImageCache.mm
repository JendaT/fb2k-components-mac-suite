//
//  ArtistImageCache.mm
//  foo_jl_biography_mac
//
//  core's cache of pictures with the Mac's images
//

#import "ArtistImageCache.h"
#import "BiographyServices.h"
#import "Bridge.h"
#import "MacImages.h"
#import "../API/BiographyAPIConstants.h"
#include "Services.h"
#include "biography/BiographySettings.h"
#include "biography/ImageCache.h"
#import <CoreServices/CoreServices.h>
#import <ImageIO/ImageIO.h>

using jl::Bytes, jl::ByteView, jl::biography::ImageCache, jl::biography::PictureOutcome, jl::biography::PictureRef, jl::biography::PictureSize;

namespace {
struct MacPicture final : jl::biography::Picture {
    explicit MacPicture(NSImage *i) : image(i) { size = jl::size(i.size); }
    NSImage *const image;
};

PictureRef pictureOf(NSImage *image) { return image ? PictureRef(std::make_shared<MacPicture>(image)) : PictureRef(); }
NSImage *imageOf(const PictureRef &picture) { return picture ? static_cast<const MacPicture &>(*picture).image : nil; }

struct MacPictureCodec final : jl::biography::PictureCodec {
    PictureRef open(ByteView file) override {
        return decode(file, 0);                                    // NSImage would decode it on the main thread, when it is drawn first
    }

    PictureRef decode(ByteView file, int longestEdge) override {
        @autoreleasepool {
            CGImageRef cgImage = jl::newDecoded(file, longestEdge);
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

ArtistImageOutcome fromCore(PictureOutcome outcome) {
    switch (outcome) {
        case PictureOutcome::There: return ArtistImageOutcomeThere;
        case PictureOutcome::NoPicture: return ArtistImageOutcomeNoPicture;
        case PictureOutcome::Failed: break;
    }
    return ArtistImageOutcomeFailed;
}
}

@implementation ArtistImageCache {
    std::unique_ptr<ImageCache> _core;
    jl::SettingsChanged::Token _changes;
}

+ (instancetype)shared {
    static ArtistImageCache *instance = [[ArtistImageCache alloc] init];
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        const jl::Services &s = jl::biography::services();
        _core = std::make_unique<ImageCache>(jl::biography::cacheFolder("images"), jl::biography::readPictureLimit(jl::biography::settings()), std::make_shared<MacPictureCodec>(),
                                             jl::makeHttpClient({.userAgent = jl::str(kBiographyUserAgent), .cookies = true, .diskCache = true}),
                                             s.files, s.executor, s.clock, s.log);
        ImageCache *core = _core.get();                            // which outlives the token
        _changes = jl::biography::settingsChanged().add([core](const jl::SettingsChange &) {
            core->setLimit(jl::biography::readPictureLimit(jl::biography::settings()));
        });
    }
    return self;
}

- (nullable NSImage *)cachedImageForURL:(NSURL *)url size:(ArtistImageCacheSize)size {
    return imageOf(_core->find(jl::str(url.absoluteString), toCore(size)));
}

- (void)loadImageFromURL:(NSURL *)url
                    size:(ArtistImageCacheSize)size
              completion:(void (^)(NSImage * _Nullable image, ArtistImageOutcome outcome))completion {
    void (^done)(NSImage *, ArtistImageOutcome) = [completion copy];
    _core->load(jl::str(url.absoluteString), toCore(size), [done](const PictureRef &picture, PictureOutcome outcome) {
        done(imageOf(picture), fromCore(outcome));
    });
}

- (void)prefetchImages:(NSArray<NSURL *> *)urls size:(ArtistImageCacheSize)size {
    std::vector<std::string> all;
    for (NSURL *url in urls) all.push_back(jl::str(url.absoluteString));
    _core->loadAhead(all, toCore(size));
}

- (void)clear {
    _core->clear();
}

- (unsigned long long)bytesOnDisk {
    return _core->bytesOnDisk();
}

@end
