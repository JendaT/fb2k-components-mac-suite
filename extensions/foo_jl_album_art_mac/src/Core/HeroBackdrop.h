//
//  HeroBackdrop.h
//  foo_jl_album_art_mac
//
//  The Hero view's backdrop: the cover blurred, tone-mapped into the scheme's
//  OKLab band, with a radial fade baked into its alpha. Made once per track
//  and appearance (dark and light), off main, from the 256 px thumbnail; the
//  view scales it up behind the cover over the scheme's base.
//
//  Steps, on a 64x64 sRGB RGBA8 premultiplied-last bitmap:
//  1. Fill with the scheme's base, then draw the image aspect-fill with high
//     interpolation, so a transparent cover takes the base colour and every
//     pixel is opaque. Read back as straight floats.
//  2. Three passes of a separable box blur of radius 4, edges clamped.
//  3. Each pixel, in OKLCh: L' = bandLMin + (bandLMax - bandLMin) x L,
//     C' = min(1.15 C, bandChromaMax), hue kept, then gamut-mapped (fromOKLCh).
//     The band starts at the base, so a dark cover in the dark scheme is a
//     faint glow just above the base, never a halo darker than it.
//  4. The fade: alpha 1 out to r = 0.35, a smoothstep down to 0 at r = 1, and
//     0 beyond, where r is the pixel centre's distance from the middle over
//     half the side. The colour is premultiplied by the 8-bit alpha.
//  The fade lives in the image, so the view needs no mask and an offscreen
//  render shows exactly what the screen does.
//
//  Core Graphics and common/ArtPalette.h only; no state, safe on any thread,
//  deterministic for the same input and binary. Returns +1, or NULL for a null
//  image. Tested by Tests/HeroBackdropTests.mm.
//

#pragma once

#include "common/ArtPalette.h"

#include <CoreGraphics/CoreGraphics.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace albumart_hero {

inline constexpr int kBackdropSide = 64;
inline constexpr int kBackdropBlurRadius = 4;
inline constexpr int kBackdropBlurPasses = 3;
inline constexpr double kBackdropFullAlphaRadius = 0.35;
inline constexpr double kBackdropChromaGain = 1.15;

// 1 for r <= 0.35, a smoothstep down to 0 at r = 1, 0 beyond. Never rises with r.
inline double backdropFadeAlpha(double r) {
    if (!(r > kBackdropFullAlphaRadius)) return 1.0;
    if (r >= 1.0) return 0.0;
    const double t = (r - kBackdropFullAlphaRadius) / (1.0 - kBackdropFullAlphaRadius);
    return 1.0 - t * t * (3.0 - 2.0 * t);
}

namespace backdrop_detail {

// One box-blur pass along rows (horizontal) or columns, edges clamped.
inline void boxBlurPass(std::vector<float>& rgb, std::vector<float>& scratch, bool horizontal) {
    const int n = kBackdropSide, radius = kBackdropBlurRadius;
    const float scale = 1.0f / float(2 * radius + 1);
    for (int line = 0; line < n; ++line) {
        for (int i = 0; i < n; ++i) {
            float sum[3] = {0, 0, 0};
            for (int k = -radius; k <= radius; ++k) {
                const int j = std::min(n - 1, std::max(0, i + k));
                const int x = horizontal ? j : line, y = horizontal ? line : j;
                const float* p = &rgb[size_t(y * n + x) * 3];
                sum[0] += p[0];
                sum[1] += p[1];
                sum[2] += p[2];
            }
            const int x = horizontal ? i : line, y = horizontal ? line : i;
            float* q = &scratch[size_t(y * n + x) * 3];
            q[0] = sum[0] * scale;
            q[1] = sum[1] * scale;
            q[2] = sum[2] * scale;
        }
    }
    rgb.swap(scratch);
}

inline uint8_t toByte(double v) { return static_cast<uint8_t>(std::lround(std::min(255.0, std::max(0.0, v)))); }

}  // namespace backdrop_detail

inline CGImageRef createHeroBackdrop(CGImageRef image, const jl::palette::Scheme& s) {
    namespace pal = jl::palette;
    if (!image) return nullptr;
    const size_t iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
    if (iw == 0 || ih == 0) return nullptr;

    const int n = kBackdropSide;
    const size_t bytesPerRow = size_t(n) * 4;
    std::vector<uint8_t> pixels(bytesPerRow * n, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return nullptr;
    CGContextRef context = CGBitmapContextCreate(pixels.data(), n, n, 8, bytesPerRow, srgb,
                                                 static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    if (!context) {
        CGColorSpaceRelease(srgb);
        return nullptr;
    }

    // 1. Base, then the image aspect-fill.
    CGContextSetRGBFillColor(context, s.base.r, s.base.g, s.base.b, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, n, n));
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    const double scale = std::max(double(n) / double(iw), double(n) / double(ih));
    const double dw = double(iw) * scale, dh = double(ih) * scale;
    CGContextDrawImage(context, CGRectMake((n - dw) / 2.0, (n - dh) / 2.0, dw, dh), image);

    std::vector<float> rgb(size_t(n) * n * 3), scratch(size_t(n) * n * 3);
    for (int y = 0; y < n; ++y) {
        for (int x = 0; x < n; ++x) {
            const uint8_t* p = &pixels[size_t(y) * bytesPerRow + size_t(x) * 4];
            const float a = p[3] > 0 ? float(p[3]) : 1.0f;  // opaque after the base fill; guarded anyway
            float* q = &rgb[size_t(y * n + x) * 3];
            q[0] = std::min(1.0f, float(p[0]) / a);
            q[1] = std::min(1.0f, float(p[1]) / a);
            q[2] = std::min(1.0f, float(p[2]) / a);
        }
    }

    // 2. Blur.
    for (int pass = 0; pass < kBackdropBlurPasses; ++pass) {
        backdrop_detail::boxBlurPass(rgb, scratch, true);
        backdrop_detail::boxBlurPass(rgb, scratch, false);
    }

    // 3 and 4. Tone-map into the band, fade, premultiply.
    const double half = n / 2.0;
    const double span = s.bandLMax - s.bandLMin;
    for (int y = 0; y < n; ++y) {
        for (int x = 0; x < n; ++x) {
            const float* q = &rgb[size_t(y * n + x) * 3];
            double L = 0, C = 0, h = 0;
            pal::toOKLCh(jl::Rgba{q[0], q[1], q[2]}, &L, &C, &h);
            L = std::min(1.0, std::max(0.0, L));
            const jl::Rgba mapped =
                pal::fromOKLCh(s.bandLMin + span * L, std::min(kBackdropChromaGain * C, s.bandChromaMax), h);
            const double r = std::hypot(x + 0.5 - half, y + 0.5 - half) / half;
            const uint8_t a8 = backdrop_detail::toByte(backdropFadeAlpha(r) * 255.0);
            uint8_t* p = &pixels[size_t(y) * bytesPerRow + size_t(x) * 4];
            p[0] = backdrop_detail::toByte(mapped.r * a8);
            p[1] = backdrop_detail::toByte(mapped.g * a8);
            p[2] = backdrop_detail::toByte(mapped.b * a8);
            p[3] = a8;
        }
    }

    CGImageRef out = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    CGColorSpaceRelease(srgb);
    return out;
}

}  // namespace albumart_hero
