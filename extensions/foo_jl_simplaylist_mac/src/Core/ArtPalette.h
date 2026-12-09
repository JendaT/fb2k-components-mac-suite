//
//  ArtPalette.h
//  foo_simplaylist_mac
//
//  Colours taken from a cover: its dominant colour, and two schemes built on
//  it, dark and light. A scheme holds the Hero view's background (base), its
//  text colours, the OKLab band its blurred backdrop is mapped into, and the
//  wash SimPlaylist lays over an album group.
//
//  Pure: Core Graphics and the C++17 standard library only. No Foundation
//  objects, no AppKit, no foobar2000 SDK, no state, safe on any thread.
//  Header-only, so a copy needs no build-list change. Deterministic: fixed
//  loop order, integer box averages, ties go to the lowest index, so the same
//  pixels give bit-identical output from the same binary.
//
//  Sampling
//  - paletteFromImage draws the image into a 32x32 sRGB RGBA8
//    premultiplied-last context with high interpolation (colour-managed:
//    Core Graphics converts from the image's colour space), then reads it
//    with paletteFromPixels. A null image is invalid.
//  - paletteFromPixels takes RGBA8 bytes, alpha last, straight or
//    premultiplied. Larger than 32 on a side, it box-averages integer blocks of
//    ceil(side / 32) pixels on that axis (the last block may be partial):
//    alpha-weighted sums in integers, one division at the end, which also
//    unpremultiplies. A sample whose mean alpha is under 128 is dropped.
//    Fewer than 16 samples left means valid = false.
//
//  Analysis (OKLab, Ottosson 2020; L, C, h is its polar form)
//  1. A sample is chromatic when C >= 0.04 and 0.15 <= L <= 0.95. Its weight
//     is w = C x (1 - 0.6 x |L - 0.62|), and it goes into one of 24 hue bins
//     of 15 degrees, which sum w and w x (L, a, b).
//  2. vivid: chromatic samples are at least 10% of the samples kept.
//  3. Vivid: the bins are smoothed circularly, s[i] = 0.5 w[i-1] + w[i] +
//     0.5 w[i+1]; the winner is the largest s (ties: lowest bin); dominant is
//     the w-weighted mean OKLab of the winner and its two neighbours.
//     Neutral: dominant is the plain mean OKLab of every sample kept, with its
//     chroma scaled down to at most 0.015.
//     Either way it is gamut-mapped into sRGB (fromOKLCh).
//  4. Schemes, in OKLCh at the dominant's hue. Cd is the dominant's chroma when
//     vivid, 0 when neutral or invalid (so those schemes are grey):
//
//                   dark                        light
//     base          L 0.20, C min(.35Cd, .04)   L 0.955, C min(.25Cd, .03)
//     text          L 0.98, C min(.10Cd, .01)   L 0.22,  C min(.20Cd, .03)
//     secondaryText L 0.82, C min(.20Cd, .03)   L 0.40,  C min(.30Cd, .04)
//     band L        0.20 (the base) to 0.40     0.84 to 0.955 (the base)
//     band C        at most 0.10                at most 0.06
//     wash          L 0.45, C min(1.8Cd, .16)   L 0.74,  C min(1.8Cd, .14)
//     washTopAlpha  cap 0.45                    cap 0.30
//
//     The wash boosts the dominant's chroma by 1.8 (kWashChromaBoost), as
//     most covers' dominant is muted. washFloorAlpha = 0.6 x washTopAlpha. A
//     neutral or invalid palette halves washTopAlpha after the wash contrast
//     step below.
//     The band starts at the base: a dark cover in the dark scheme maps to a
//     faint glow just above the base, never a halo darker than it, and a white
//     cover in the light scheme fades into the base.
//
//  Contrast rule: hero text
//  The Hero view maps its blurred backdrop into the band (any hue, chroma up
//  to the cap), fades it over the base, and keeps its text out of the cover's
//  shadow beyond kShadowAllowance. So the colours that can sit behind the text
//  are, and the text is checked against all of them (WCAG 2.x contrast):
//  - the base;
//  - each band edge (bandLMin, bandLMax) in grey and at the chroma cap, every
//    5 degrees of hue (luminance is close to linear in chroma over 0..cap at
//    a fixed L and hue, so the two ends bound what lies between);
//  - 25/50/75% sRGB mixes of opposite hues at the cap, at both edges;
//  - each band edge colour over the base at 25/50/75%;
//  - light scheme only: all of the above darkened by black at
//    kShadowAllowance (the edge of the cover shadow). In the dark scheme a
//    black shadow only raises the contrast of light text.
//  text must reach 7:1 and secondaryText 4.5:1. With the constants above both
//  already do at every hue (worst about 8.3 and 5.0 dark, 9.4 and 4.9 light
//  with the shadow). Should one ever fall short, its L moves away from the
//  band in steps of 0.01, at most 30 steps. No scrim is needed anywhere.
//
//  Contrast rule: wash
//  The wash, SourceOver at washTopAlpha, over four references: #FFFFFF and
//  #F0F0F0 (light), #1E1E1E and #2A2A2A (dark). On each washed reference
//  labelColor (black at 0.85, or white at 0.85) must reach 7:1, and
//  secondaryLabelColor (black at 0.50, or white at 0.55) must keep at least 85%
//  of the contrast it has on the plain reference. washTopAlpha starts at the
//  cap and steps down by 0.01 until both hold (0 always does).
//
//  Composites are sRGB-space SourceOver (over), as Core Graphics composites.
//  Luminance decodes with the sRGB threshold 0.04045; WCAG 2.x prints
//  0.03928, which gives the same result for every 8-bit value.
//
//  A copy of Album Art's src/Core/ArtPalette.h (foo_jl_album_art_mac), which
//  is made for its Hero view (background, backdrop band and text). SimPlaylist
//  uses only the wash, for its album colours (Core/ArtWash.h). Only this
//  header comment and the namespace line differ from Album Art's; keep the
//  rest identical and change both copies together (D398: one unit, copied,
//  not shared/). Tests/ArtPaletteTests.mm is the port of Album Art's test and
//  carries its drift table unchanged, so the two copies can't drift apart
//  unnoticed.
//

#pragma once

#include <CoreGraphics/CoreGraphics.h>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace simplaylist::palette {

// sRGB, components 0..1, opaque.
struct RGB {
    double r = 0, g = 0, b = 0;
};

struct Scheme {
    RGB base;                                              // hero background, opaque
    RGB text, secondaryText;                               // hero title; artist and album
    double bandLMin = 0, bandLMax = 0, bandChromaMax = 0;  // OKLab band; the base's L is one end of it
    RGB wash;                                              // SimPlaylist group wash, SourceOver
    double washTopAlpha = 0, washFloorAlpha = 0;
};

struct Palette {
    bool valid = false;           // false: null image, or fewer than 16 samples kept
    bool vivid = false;           // the art has colour (analysis step 2)
    RGB dominant{0.5, 0.5, 0.5};  // invalid: (0.5, 0.5, 0.5)
    Scheme dark, light;           // always filled; neutral and invalid palettes get grey schemes
};

inline constexpr int kSampleSide = 32;
inline constexpr double kShadowAllowance = 0.04;  // black over the light hero where text may sit

inline void toOKLCh(RGB c, double* L, double* C, double* hDegrees);
inline RGB fromOKLCh(double L, double C, double hDegrees);  // gamut-mapped: bisect C, 16 steps, at fixed L and h
inline double relativeLuminance(RGB c);                     // WCAG 2.x
inline double contrastRatio(RGB a, RGB b);                  // WCAG 2.x
inline RGB over(RGB top, double alpha, RGB under);          // sRGB-space SourceOver, as Core Graphics composites
inline Palette paletteFromPixels(const uint8_t* rgba, int width, int height, size_t bytesPerRow,
                                 bool premultiplied);       // RGBA8, alpha last
inline Palette paletteFromImage(CGImageRef image);

namespace detail {

inline constexpr double kPi = 3.14159265358979323846;
inline constexpr int kMinSamples = 16;
inline constexpr int kHueBins = 24;
inline constexpr double kChromaticMinC = 0.04;
inline constexpr double kChromaticMinL = 0.15;
inline constexpr double kChromaticMaxL = 0.95;
inline constexpr double kNeutralMaxC = 0.015;
inline constexpr double kTextContrast = 7.0;
inline constexpr double kSecondaryContrast = 4.5;
inline constexpr double kTextStepL = 0.01;
inline constexpr int kTextMaxSteps = 30;
inline constexpr double kGamutEpsilon = 1e-6;
inline constexpr int kGamutSteps = 16;
inline constexpr double kWashChromaBoost = 1.8;
inline constexpr double kWashFloorShare = 0.6;

inline double clamp01(double x) {
    if (!(x > 0)) return 0;  // also NaN
    if (x > 1) return 1;
    return x;
}

inline double srgbToLinear(double c) {
    c = clamp01(c);
    return c <= 0.04045 ? c / 12.92 : std::pow((c + 0.055) / 1.055, 2.4);
}

inline double linearToSrgb(double c) {
    c = clamp01(c);
    return c <= 0.0031308 ? 12.92 * c : 1.055 * std::pow(c, 1.0 / 2.4) - 0.055;
}

struct Lab {
    double L = 0, a = 0, b = 0;
};

inline Lab linearToOKLab(double r, double g, double b) {
    const double l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
    const double m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
    const double s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;
    const double l_ = std::cbrt(l), m_ = std::cbrt(m), s_ = std::cbrt(s);
    return {0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
            1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
            0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_};
}

inline void okLabToLinear(double L, double a, double b, double out[3]) {
    const double l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const double m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const double s_ = L - 0.0894841775 * a - 1.2914855480 * b;
    const double l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_;
    out[0] = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    out[1] = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    out[2] = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
}

inline Lab rgbToOKLab(RGB c) { return linearToOKLab(srgbToLinear(c.r), srgbToLinear(c.g), srgbToLinear(c.b)); }

inline double hueDegrees(double a, double b) {
    double h = std::atan2(b, a) * (180.0 / kPi);
    if (h < 0) h += 360.0;
    if (!(h < 360.0)) h = 0;  // -0 or rounding up to 360, and NaN
    return h;
}

inline bool inGamut(const double lin[3]) {
    for (int i = 0; i < 3; ++i) {
        if (!(lin[i] >= -kGamutEpsilon && lin[i] <= 1.0 + kGamutEpsilon)) return false;
    }
    return true;
}

// The analysis's view of one sample.
struct Sample {
    double L, a, b, C, h;
};

inline Sample sampleOf(RGB c) {
    const Lab lab = rgbToOKLab(c);
    return {lab.L, lab.a, lab.b, std::hypot(lab.a, lab.b), hueDegrees(lab.a, lab.b)};
}

// The lowest and highest relative luminance among colours.
struct LumaRange {
    double minY = 1, maxY = 0;
    void add(RGB c) {
        const double y = relativeLuminance(c);
        minY = std::min(minY, y);
        maxY = std::max(maxY, y);
    }
};

// Every colour that can sit behind hero text (the contrast rule in the header
// comment), as the luminance range it spans.
inline LumaRange heroBackgrounds(const Scheme& s, bool light) {
    const RGB black{0, 0, 0};
    const double shadow = light ? kShadowAllowance : 0.0;
    LumaRange range;
    auto add = [&](RGB c) {
        range.add(c);
        if (shadow > 0) range.add(over(black, shadow, c));
    };
    const double mixes[3] = {0.25, 0.5, 0.75};
    auto addOverBase = [&](RGB c) {
        add(c);
        for (double t : mixes) add(over(c, t, s.base));
    };
    add(s.base);
    const double edges[2] = {s.bandLMin, s.bandLMax};
    for (double L : edges) {
        constexpr int kHues = 72;  // every 5 degrees
        RGB atCap[kHues];
        for (int i = 0; i < kHues; ++i) atCap[i] = fromOKLCh(L, s.bandChromaMax, 5.0 * i);
        addOverBase(fromOKLCh(L, 0, 0));
        for (int i = 0; i < kHues; ++i) {
            addOverBase(atCap[i]);
            // Opposite hues: t and 1 - t are both in mixes, so half the circle covers both orders
            if (i < kHues / 2) {
                for (double t : mixes) add(over(atCap[i], t, atCap[i + kHues / 2]));
            }
        }
    }
    return range;
}

// The lowest contrast a colour of luminance y has against the range: exact
// when y lies outside it, 1 (fails) when inside.
inline double worstContrast(double y, const LumaRange& range) {
    if (y >= range.maxY) return (y + 0.05) / (range.maxY + 0.05);
    if (y <= range.minY) return (range.minY + 0.05) / (y + 0.05);
    return 1.0;
}

// The text colour at L, C, h, moved away from the band (direction +1 is up)
// until it reaches the target against the range, at most kTextMaxSteps steps.
inline RGB textColour(double L, double C, double h, double direction, double target, const LumaRange& range) {
    RGB c = fromOKLCh(L, C, h);
    for (int step = 1; step <= kTextMaxSteps && worstContrast(relativeLuminance(c), range) < target; ++step) {
        c = fromOKLCh(L + direction * kTextStepL * step, C, h);
    }
    return c;
}

// The wash contrast rule in the header comment, at one alpha.
inline bool washReadable(RGB wash, double alpha, bool light) {
    const RGB white{1, 1, 1}, black{0, 0, 0};
    const RGB refs[2] = {light ? white : RGB{30 / 255.0, 30 / 255.0, 30 / 255.0},
                         light ? RGB{240 / 255.0, 240 / 255.0, 240 / 255.0} : RGB{42 / 255.0, 42 / 255.0, 42 / 255.0}};
    const RGB ink = light ? black : white;
    const double labelAlpha = 0.85;
    const double secondaryAlpha = light ? 0.50 : 0.55;
    for (const RGB& ref : refs) {
        const RGB bg = over(wash, alpha, ref);
        if (contrastRatio(over(ink, labelAlpha, bg), bg) < 7.0) return false;
        const double plain = contrastRatio(over(ink, secondaryAlpha, ref), ref);
        if (contrastRatio(over(ink, secondaryAlpha, bg), bg) < 0.85 * plain) return false;
    }
    return true;
}

// One scheme's constants (the table in the header comment). The band's base
// end is the base's own L, so the two can't disagree.
struct SchemeSpec {
    bool light;
    double baseL, baseK, baseCap;
    double textL, textK, textCap;
    double secondaryL, secondaryK, secondaryCap;
    double bandFarL, bandChromaMax;
    double washL, washCap;
    int washAlphaCapPercent;
};

inline constexpr SchemeSpec kDarkSpec{false, 0.20, 0.35, 0.04, 0.98, 0.10, 0.01, 0.82, 0.20, 0.03,
                                      0.40,  0.10, 0.45, 0.16, 45};
inline constexpr SchemeSpec kLightSpec{true, 0.955, 0.25, 0.03, 0.22, 0.20, 0.03, 0.40, 0.30, 0.04,
                                       0.84, 0.06,  0.74, 0.14, 30};

inline Scheme makeScheme(const SchemeSpec& spec, double hue, double chroma, bool neutral) {
    Scheme s;
    s.base = fromOKLCh(spec.baseL, std::min(spec.baseK * chroma, spec.baseCap), hue);
    s.bandLMin = spec.light ? spec.bandFarL : spec.baseL;
    s.bandLMax = spec.light ? spec.baseL : spec.bandFarL;
    s.bandChromaMax = spec.bandChromaMax;

    const LumaRange behind = heroBackgrounds(s, spec.light);
    const double away = spec.light ? -1.0 : 1.0;
    s.text = textColour(spec.textL, std::min(spec.textK * chroma, spec.textCap), hue, away, kTextContrast, behind);
    s.secondaryText = textColour(spec.secondaryL, std::min(spec.secondaryK * chroma, spec.secondaryCap), hue, away,
                                 kSecondaryContrast, behind);

    s.wash = fromOKLCh(spec.washL, std::min(kWashChromaBoost * chroma, spec.washCap), hue);
    int percent = spec.washAlphaCapPercent;
    while (percent > 0 && !washReadable(s.wash, percent / 100.0, spec.light)) --percent;
    s.washTopAlpha = percent / 100.0;
    if (neutral) s.washTopAlpha *= 0.5;
    s.washFloorAlpha = kWashFloorShare * s.washTopAlpha;
    return s;
}

inline Palette paletteFromSamples(const std::vector<Sample>& samples) {
    Palette p;
    p.dominant = RGB{0.5, 0.5, 0.5};
    const size_t kept = samples.size();
    double hue = 0, chroma = 0;
    bool neutral = true;

    if (kept >= static_cast<size_t>(kMinSamples)) {
        p.valid = true;
        double w[kHueBins] = {}, wL[kHueBins] = {}, wa[kHueBins] = {}, wb[kHueBins] = {};
        size_t chromatic = 0;
        for (const Sample& s : samples) {
            if (s.C < kChromaticMinC || s.L < kChromaticMinL || s.L > kChromaticMaxL) continue;
            const double weight = s.C * (1.0 - 0.6 * std::fabs(s.L - 0.62));
            const int bin = std::min(kHueBins - 1, std::max(0, static_cast<int>(s.h / 15.0)));
            w[bin] += weight;
            wL[bin] += weight * s.L;
            wa[bin] += weight * s.a;
            wb[bin] += weight * s.b;
            ++chromatic;
        }
        p.vivid = chromatic * 10 >= kept;

        if (p.vivid) {
            int winner = 0;
            double best = -1;
            for (int i = 0; i < kHueBins; ++i) {
                const double smooth =
                    0.5 * w[(i + kHueBins - 1) % kHueBins] + w[i] + 0.5 * w[(i + 1) % kHueBins];
                if (smooth > best) {
                    best = smooth;
                    winner = i;
                }
            }
            double sw = 0, sL = 0, sa = 0, sb = 0;
            for (int d = -1; d <= 1; ++d) {
                const int i = (winner + d + kHueBins) % kHueBins;
                sw += w[i];
                sL += wL[i];
                sa += wa[i];
                sb += wb[i];
            }
            // sw > 0: every chromatic sample weighs more than 0 and the winner's window holds one
            const double a = sa / sw, b = sb / sw;
            p.dominant = fromOKLCh(sL / sw, std::hypot(a, b), hueDegrees(a, b));
            toOKLCh(p.dominant, nullptr, &chroma, &hue);
            neutral = false;
        } else {
            double sL = 0, sa = 0, sb = 0;
            for (const Sample& s : samples) {
                sL += s.L;
                sa += s.a;
                sb += s.b;
            }
            const double n = static_cast<double>(kept);
            const double a = sa / n, b = sb / n;
            p.dominant = fromOKLCh(sL / n, std::min(std::hypot(a, b), kNeutralMaxC), hueDegrees(a, b));
        }
    }

    p.dark = makeScheme(kDarkSpec, hue, neutral ? 0.0 : chroma, neutral);
    p.light = makeScheme(kLightSpec, hue, neutral ? 0.0 : chroma, neutral);
    return p;
}

}  // namespace detail

// sRGB to OKLCh: L 0..1, C >= 0, h in degrees, 0 <= h < 360. Any output may be null.
inline void toOKLCh(RGB c, double* L, double* C, double* hDegrees) {
    const detail::Lab lab = detail::rgbToOKLab(c);
    if (L) *L = lab.L;
    if (C) *C = std::hypot(lab.a, lab.b);
    if (hDegrees) *hDegrees = detail::hueDegrees(lab.a, lab.b);
}

// OKLCh to sRGB, gamut-mapped: at a fixed L (clamped to 0..1) and h, C is
// bisected 16 times down to the largest that fits sRGB. Components 0..1.
inline RGB fromOKLCh(double L, double C, double hDegrees) {
    L = detail::clamp01(L);
    if (!(C > 0)) C = 0;
    if (!std::isfinite(hDegrees)) hDegrees = 0;
    const double rad = hDegrees * (detail::kPi / 180.0);
    const double ca = std::cos(rad), sa = std::sin(rad);
    double lin[3];
    detail::okLabToLinear(L, C * ca, C * sa, lin);
    if (!detail::inGamut(lin)) {
        double lo = 0, hi = C;
        for (int i = 0; i < detail::kGamutSteps; ++i) {
            const double mid = 0.5 * (lo + hi);
            detail::okLabToLinear(L, mid * ca, mid * sa, lin);
            if (detail::inGamut(lin)) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        detail::okLabToLinear(L, lo * ca, lo * sa, lin);
    }
    return {detail::linearToSrgb(lin[0]), detail::linearToSrgb(lin[1]), detail::linearToSrgb(lin[2])};
}

// WCAG 2.x relative luminance.
inline double relativeLuminance(RGB c) {
    return 0.2126 * detail::srgbToLinear(c.r) + 0.7152 * detail::srgbToLinear(c.g) +
           0.0722 * detail::srgbToLinear(c.b);
}

// WCAG 2.x contrast ratio, 1..21, either order.
inline double contrastRatio(RGB a, RGB b) {
    const double ya = relativeLuminance(a), yb = relativeLuminance(b);
    return (std::max(ya, yb) + 0.05) / (std::min(ya, yb) + 0.05);
}

// top at alpha (clamped to 0..1) SourceOver under, per sRGB component, as Core
// Graphics composites.
inline RGB over(RGB top, double alpha, RGB under) {
    const double t = detail::clamp01(alpha);
    return {t * top.r + (1 - t) * under.r, t * top.g + (1 - t) * under.g, t * top.b + (1 - t) * under.b};
}

// RGBA8, alpha last, rows bytesPerRow apart. See Sampling in the header comment.
inline Palette paletteFromPixels(const uint8_t* rgba, int width, int height, size_t bytesPerRow,
                                 bool premultiplied) {
    std::vector<detail::Sample> samples;
    if (rgba && width > 0 && height > 0 && bytesPerRow >= static_cast<size_t>(width) * 4) {
        const int64_t w = width, h = height, side = kSampleSide;
        const int64_t blockX = (w + side - 1) / side, blockY = (h + side - 1) / side;
        const int64_t cellsX = (w + blockX - 1) / blockX, cellsY = (h + blockY - 1) / blockY;
        samples.reserve(static_cast<size_t>(cellsX * cellsY));
        for (int64_t cy = 0; cy < cellsY; ++cy) {
            const int64_t y0 = cy * blockY, y1 = std::min(h, y0 + blockY);
            for (int64_t cx = 0; cx < cellsX; ++cx) {
                const int64_t x0 = cx * blockX, x1 = std::min(w, x0 + blockX);
                // Colour sums are premultiplied and scaled by 255 x 255, so straight
                // and premultiplied input meet in one scale.
                uint64_t sr = 0, sg = 0, sb = 0, sa = 0, n = 0;
                for (int64_t y = y0; y < y1; ++y) {
                    const uint8_t* p = rgba + static_cast<size_t>(y) * bytesPerRow + static_cast<size_t>(x0) * 4;
                    for (int64_t x = x0; x < x1; ++x, p += 4) {
                        const uint64_t a = p[3];
                        const uint64_t scale = premultiplied ? 255 : a;
                        sr += p[0] * scale;
                        sg += p[1] * scale;
                        sb += p[2] * scale;
                        sa += a;
                        ++n;
                    }
                }
                if (sa < 128 * n) continue;  // mean alpha under 128
                const double d = 255.0 * static_cast<double>(sa);
                samples.push_back(detail::sampleOf(
                    RGB{std::min(1.0, sr / d), std::min(1.0, sg / d), std::min(1.0, sb / d)}));
            }
        }
    }
    return detail::paletteFromSamples(samples);
}

// See Sampling in the header comment. Null gives an invalid palette.
inline Palette paletteFromImage(CGImageRef image) {
    if (!image) return detail::paletteFromSamples({});
    const size_t side = kSampleSide, bytesPerRow = side * 4;
    std::vector<uint8_t> pixels(bytesPerRow * side, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return detail::paletteFromSamples({});
    // The default byte order (none given) lays each pixel out as R, G, B, A.
    CGContextRef context = CGBitmapContextCreate(pixels.data(), side, side, 8, bytesPerRow, srgb,
                                                 static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    if (!context) return detail::paletteFromSamples({});
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
    CGContextRelease(context);
    return paletteFromPixels(pixels.data(), kSampleSide, kSampleSide, bytesPerRow, true);
}

}  // namespace
