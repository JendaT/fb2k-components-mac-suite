//
//  ArtPalette.h
//  foo_simplaylist_mac
//
//  A cover's palette from a CGImage: core/common/ArtPalette.h holds the colours' rules, this draws the image for it. Of
//  the two schemes SimPlaylist uses only the wash, for its album colours (Core/ArtWashImage.h).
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

// The image drawn into a 32 x 32 sRGB RGBA8 premultiplied-last context with high interpolation, colour-managed: Core
// Graphics converts from the image's colour space. Rows top first, kSampleRow bytes each. Empty if there's no image.
inline constexpr size_t kSampleRow = size_t(kSampleSide) * 4;
inline std::vector<uint8_t> sampleOf(CGImageRef image) {
    if (!image) return {};
    const size_t side = kSampleSide;
    std::vector<uint8_t> pixels(kSampleRow * side, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return {};
    // The default byte order (none given) lays each pixel out as R, G, B, A.
    CGContextRef context = CGBitmapContextCreate(pixels.data(), side, side, 8, kSampleRow, srgb,
                                                 static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    if (!context) return {};
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
    CGContextRelease(context);
    return pixels;
}

// A null image gives an invalid palette.
inline Palette paletteFromImage(CGImageRef image) {
    const std::vector<uint8_t> pixels = sampleOf(image);
    if (pixels.empty()) return paletteFromPixels(nullptr, 0, 0, 0, true);
    return paletteFromPixels(pixels.data(), kSampleSide, kSampleSide, kSampleRow, true);
}

}  // namespace simplaylist::palette
