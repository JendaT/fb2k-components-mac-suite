//
//  NowPlayingCore.h
//  foo_jl_shellvanced_mac
//
//  Pure colour decisions for the Now Playing page. No SDK, no AppKit:
//  compiled standalone by Tests/NowPlayingCoreTests.cpp.
//

#pragma once

#include <algorithm>
#include <cstddef>

namespace nowplaying {

// Components 0..1, linear (no gamma handling: the tint is a mood, not a match).
struct RGB { double r, g, b; };

// Brightest the page background may be (white text stays readable on it).
inline constexpr double kMaxBackgroundLuminance = 0.20;
// Darkest it may be: pure black art gets a faint lift so the page is not a void.
inline constexpr double kMinBackgroundLuminance = 0.025;

// Rec.709 relative luminance on the given components.
inline double luminance(RGB c) { return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b; }

// Background colour for a cover whose average colour is `average`: same hue,
// darkened until its luminance is <= kMaxBackgroundLuminance, and lifted
// towards a dim grey when it is almost black. Already-dark colours pass through.
inline RGB backgroundTint(RGB average) {
    auto clamp01 = [](double v) { return std::min(1.0, std::max(0.0, v)); };
    RGB c{clamp01(average.r), clamp01(average.g), clamp01(average.b)};

    double l = luminance(c);
    if (l > kMaxBackgroundLuminance) {
        double k = kMaxBackgroundLuminance / l;   // uniform scale keeps the hue
        return {c.r * k, c.g * k, c.b * k};
    }
    if (l < kMinBackgroundLuminance) {
        // Mix with grey so black reaches the floor; the remaining colour keeps
        // the hue direction. Solve l + t*(g - l) = floor with grey g = floor*2.
        const double grey = kMinBackgroundLuminance * 2.0;
        double t = (kMinBackgroundLuminance - l) / (grey - l);
        return {c.r + t * (grey - c.r), c.g + t * (grey - c.g), c.b + t * (grey - c.b)};
    }
    return c;
}

// Representative colour of a cover from premultiplied 8-bit RGBA pixels (a
// small downsample). Saturated pixels weigh more than greys, so a white
// border or a grey frame doesn't wash out a colourful sleeve. Transparent or
// empty input gives black.
inline RGB coverColour(const unsigned char* rgba, size_t pixelCount) {
    double r = 0, g = 0, b = 0, total = 0;
    for (size_t i = 0; i < pixelCount; i++) {
        const unsigned char* p = rgba + 4 * i;
        if (p[3] == 0) continue;
        double a = p[3] / 255.0;
        double pr = std::min(1.0, p[0] / 255.0 / a);
        double pg = std::min(1.0, p[1] / 255.0 / a);
        double pb = std::min(1.0, p[2] / 255.0 / a);
        double mx = std::max({pr, pg, pb}), mn = std::min({pr, pg, pb});
        double saturation = mx > 0 ? (mx - mn) / mx : 0;
        double w = a * (0.15 + saturation);
        r += pr * w; g += pg * w; b += pb * w; total += w;
    }
    if (total <= 0) return {0, 0, 0};
    return {r / total, g / total, b / total};
}

// Bottom stop of the page gradient: the tint pushed further down.
inline RGB gradientBottom(RGB tint) { return {tint.r * 0.35, tint.g * 0.35, tint.b * 0.35}; }

}  // namespace nowplaying
