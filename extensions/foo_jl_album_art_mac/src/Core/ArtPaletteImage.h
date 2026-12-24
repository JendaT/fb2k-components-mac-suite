//
//  ArtPaletteImage.h
//  foo_jl_album_art_mac
//
//  The palette (common/ArtPalette.h) of a CGImage. It is drawn into a 32x32
//  sRGB RGBA8 premultiplied-last context with high interpolation
//  (colour-managed: Core Graphics converts from the image's colour space), then
//  read with paletteFromPixels. A null image is invalid.
//
//  Core Graphics only, no state, safe on any thread. Tested by
//  Tests/ArtPaletteTests.mm.
//

#pragma once

#include "common/ArtPalette.h"

#include <CoreGraphics/CoreGraphics.h>

#include <cstdint>
#include <vector>

namespace albumart {

inline jl::palette::Palette paletteFromImage(CGImageRef image) {
    const int side = jl::palette::kSampleSide;
    const size_t bytesPerRow = size_t(side) * 4;
    std::vector<uint8_t> pixels(bytesPerRow * side, 0);
    CGContextRef context = nullptr;
    if (image) {
        if (CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB)) {
            // The default byte order (none given) lays each pixel out as R, G, B, A.
            context = CGBitmapContextCreate(pixels.data(), side, side, 8, bytesPerRow, srgb,
                                            static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
            CGColorSpaceRelease(srgb);
        }
    }
    if (!context) return jl::palette::paletteFromPixels(nullptr, 0, 0, 0, true);
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
    CGContextRelease(context);
    return jl::palette::paletteFromPixels(pixels.data(), side, side, bytesPerRow, true);
}

}  // namespace albumart
