//
//  ArtPalette.h
//  foo_simplaylist_mac
//
//  A cover's palette from a CGImage: core/common/ArtPalette.h holds the colours' rules, this draws the image for it. Of
//  the two schemes SimPlaylist uses only the wash, for its album colours (Core/ArtWash.h).
//
//  Core Graphics and the standard library only. No state, safe on any thread.
//

#pragma once

#include "common/ArtPalette.h"

#include <CoreGraphics/CoreGraphics.h>

#include <cstddef>
#include <cstdint>
#include <vector>

namespace simplaylist::palette {

using namespace jl::palette;
using jl::Rgba;

// Draws the image into a 32 x 32 sRGB RGBA8 premultiplied-last context with high interpolation, colour-managed: Core
// Graphics converts from the image's colour space. A null image gives an invalid palette.
inline Palette paletteFromImage(CGImageRef image) {
    const Palette invalid = paletteFromPixels(nullptr, 0, 0, 0, true);
    if (!image) return invalid;
    const size_t side = kSampleSide, bytesPerRow = side * 4;
    std::vector<uint8_t> pixels(bytesPerRow * side, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return invalid;
    // The default byte order (none given) lays each pixel out as R, G, B, A.
    CGContextRef context = CGBitmapContextCreate(pixels.data(), side, side, 8, bytesPerRow, srgb,
                                                 static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    if (!context) return invalid;
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
    CGContextRelease(context);
    return paletteFromPixels(pixels.data(), kSampleSide, kSampleSide, bytesPerRow, true);
}

}  // namespace simplaylist::palette
