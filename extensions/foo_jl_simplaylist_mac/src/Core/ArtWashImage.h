//
//  ArtWashImage.h
//  foo_simplaylist_mac
//
//  Album colours on an NSImage: core/simplaylist/ArtWash.h has the rules. The colours ride on the decoded image as an
//  associated object, so the view needs no data-source call for them. attachWash only before the image is handed to
//  anyone else (the decode's own thread); washOf and glowImageOf on main, from the draw.
//
//  Header-only, AppKit and the Objective-C runtime only, no SDK: the view includes it, and check_sdk_free compiles it
//  through the view.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include "ArtPalette.h"
#include "simplaylist/ArtWash.h"
#include "CoreNames.h"

#include <cstring>

namespace simplaylist::art {

namespace detail {

// The associations' keys: their addresses. An inline variable has one address in the whole binary.
inline const char kWashAssociation = 0;
inline const char kGlowImageDark = 0;
inline const char kGlowImageLight = 0;

}  // namespace detail

// The image's washes: one 32 x 32 draw gives both the palette and the cells. False, and out untouched, for a null image
// or an invalid palette.
inline bool washFromImage(CGImageRef image, ArtWash *out) {
    const std::vector<uint8_t> pixels = palette::sampleOf(image);
    if (pixels.empty()) return false;
    const auto wash = washFromPixels(pixels.data(), palette::kSampleSide, palette::kSampleSide, palette::kSampleRow, true);
    if (wash && out) *out = *wash;
    return wash.has_value();
}

// Before the image is shared: on the thread that made it, ahead of the hop that hands it over.
inline void attachWash(NSImage *image, const ArtWash &wash) {
    if (!image) return;
    NSData *bytes = [NSData dataWithBytes:&wash length:sizeof wash];
    objc_setAssociatedObject(image, &detail::kWashAssociation, bytes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// The image's wash, if it has one.
inline bool washOf(NSImage *image, ArtWash *out) {
    if (!image) return false;
    NSData *bytes = objc_getAssociatedObject(image, &detail::kWashAssociation);
    if (![bytes isKindOfClass:[NSData class]] || bytes.length != sizeof(ArtWash)) return false;
    if (out) std::memcpy(out, bytes.bytes, sizeof(ArtWash));
    return true;
}

// The appearance's glow cells as a 4 x 4 opaque sRGB image, its top row the cover's top, for the draw to scale. Made on
// main at the first draw that asks for that appearance, and kept on the image beside its wash, so it lives and dies with
// the cover. Null for an image with no wash. The image owns it: valid while the caller holds the image.
inline CGImageRef glowImageOf(NSImage *image, bool darkAppearance) {
    if (!image) return nullptr;
    const void *key = darkAppearance ? &detail::kGlowImageDark : &detail::kGlowImageLight;
    id kept = objc_getAssociatedObject(image, key);
    if (kept) return (__bridge CGImageRef)kept;
    ArtWash wash;
    if (!washOf(image, &wash)) return nullptr;
    auto bytes = glowPixels(wash.forAppearance(darkAppearance));
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return nullptr;
    CGContextRef context = CGBitmapContextCreate(bytes.data(), kGlowSide, kGlowSide, 8, kGlowSide * 4, srgb,
                                                 (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(srgb);
    if (!context) return nullptr;
    CGImageRef cells = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!cells) return nullptr;
    objc_setAssociatedObject(image, key, (__bridge id)cells, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGImageRelease(cells);
    return (__bridge CGImageRef)objc_getAssociatedObject(image, key);
}

}  // namespace simplaylist::art
