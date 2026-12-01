//
//  HeroImage.h
//  foo_jl_album_art_mac
//
//  Decodes artwork bytes for the Hero view: one CGImage no larger than
//  maxPixelSize on its longer side, with the EXIF orientation applied (a
//  portrait photo stored sideways comes out upright) and decoded at once, so
//  nothing is decoded later on the main thread. A smaller image keeps its own
//  size. The Hero decodes each image at 2048 for the cover and the start image
//  again at 256 for its palette and backdrop.
//
//  ImageIO and Core Graphics only; safe on any thread. Returns +1 (the caller
//  releases it), or NULL for empty or undecodable bytes.
//  Tested by Tests/HeroImageTests.mm.
//

#pragma once

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>

namespace albumart_hero {

inline constexpr int kHeroDisplayPixels = 2048;
inline constexpr int kHeroThumbPixels = 256;

inline CGImageRef createHeroImage(CFDataRef bytes, int maxPixelSize) {
    if (!bytes || CFDataGetLength(bytes) <= 0 || maxPixelSize <= 0) return nullptr;

    const void* sourceKeys[] = {kCGImageSourceShouldCache};
    const void* sourceValues[] = {kCFBooleanFalse};
    CFDictionaryRef sourceOptions = CFDictionaryCreate(kCFAllocatorDefault, sourceKeys, sourceValues, 1,
                                                       &kCFTypeDictionaryKeyCallBacks,
                                                       &kCFTypeDictionaryValueCallBacks);
    CGImageSourceRef source = CGImageSourceCreateWithData(bytes, sourceOptions);
    if (sourceOptions) CFRelease(sourceOptions);
    if (!source) return nullptr;
    if (CGImageSourceGetCount(source) < 1) {
        CFRelease(source);
        return nullptr;
    }

    int maxPixels = maxPixelSize;
    CFNumberRef max = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maxPixels);
    const void* keys[] = {kCGImageSourceCreateThumbnailFromImageAlways, kCGImageSourceCreateThumbnailWithTransform,
                          kCGImageSourceShouldCacheImmediately, kCGImageSourceThumbnailMaxPixelSize};
    const void* values[] = {kCFBooleanTrue, kCFBooleanTrue, kCFBooleanTrue, max};
    CFDictionaryRef options = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 4, &kCFTypeDictionaryKeyCallBacks,
                                                 &kCFTypeDictionaryValueCallBacks);
    CGImageRef image = options ? CGImageSourceCreateThumbnailAtIndex(source, 0, options) : nullptr;
    if (options) CFRelease(options);
    if (max) CFRelease(max);
    CFRelease(source);
    return image;
}

}  // namespace albumart_hero
