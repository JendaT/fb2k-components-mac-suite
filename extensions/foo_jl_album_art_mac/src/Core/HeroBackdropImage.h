//
//  HeroBackdropImage.h
//  foo_jl_album_art_mac
//
//  The Hero view's backdrop (album_art/HeroBackdrop.h) as a CGImage. Draws the
//  cover over the scheme's base in Core Graphics, and leaves the blur, the tone
//  map and the fade to core.
//
//  Core Graphics only; no state, safe on any thread. Returns +1, or NULL for a
//  null image. Tested by Tests/HeroBackdropTests.mm.
//

#pragma once

#include "album_art/HeroBackdrop.h"

#include <CoreGraphics/CoreGraphics.h>

#include <cstdint>
#include <vector>

namespace albumart_hero {

inline CGImageRef createHeroBackdrop(CGImageRef image, const jl::palette::Scheme& s) {
    if (!image) return nullptr;
    const size_t iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
    if (iw == 0 || ih == 0) return nullptr;

    const size_t n = jl::album_art::kBackdropSide;
    std::vector<uint8_t> pixels(jl::album_art::kBackdropBytes, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return nullptr;
    CGContextRef context = CGBitmapContextCreate(pixels.data(), n, n, 8, n * 4, srgb,
                                                 static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    if (!context) return nullptr;

    CGContextSetRGBFillColor(context, s.base.r, s.base.g, s.base.b, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, n, n));
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    const jl::Rect at = jl::album_art::backdropImageRect(double(iw), double(ih));
    CGContextDrawImage(context, CGRectMake(at.x, at.y, at.w, at.h), image);

    jl::album_art::makeBackdrop(pixels, s);
    CGImageRef out = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return out;
}

}  // namespace albumart_hero
