#pragma once
#include "common/Drawing.h"
JL_BEGIN
// Colours taken from a cover: its dominant colour, and two schemes built on it, dark and light. A scheme holds the Hero
// view's background (base), its text colours, the OKLab band its blurred backdrop is mapped into, and the wash
// SimPlaylist lays over an album group.
//
// Deterministic: fixed loop order, integer box averages, ties go to the lowest index, so the same pixels give
// bit-identical output from the same binary.
//
// Sampling
// - paletteFromPixels takes RGBA8 bytes, alpha last, straight or
//   premultiplied. Larger than 32 on a side, it box-averages integer blocks of
//   ceil(side / 32) pixels on that axis (the last block may be partial):
//   alpha-weighted sums in integers, one division at the end, which also
//   unpremultiplies. A sample whose mean alpha is under 128 is dropped.
//   Fewer than 16 samples left means valid = false.
//
// Analysis (OKLab, Ottosson 2020; L, C, h is its polar form)
// 1. A sample is chromatic when C >= 0.04 and 0.15 <= L <= 0.95. Its weight
//    is w = C x (1 - 0.6 x |L - 0.62|), and it goes into one of 24 hue bins
//    of 15 degrees, which sum w and w x (L, a, b).
// 2. vivid: chromatic samples are at least 10% of the samples kept.
// 3. Vivid: the bins are smoothed circularly, s[i] = 0.5 w[i-1] + w[i] +
//    0.5 w[i+1]; the winner is the largest s (ties: lowest bin); dominant is
//    the w-weighted mean OKLab of the winner and its two neighbours.
//    Neutral: dominant is the plain mean OKLab of every sample kept, with its
//    chroma scaled down to at most 0.015.
//    Either way it is gamut-mapped into sRGB (fromOKLCh).
// 4. Schemes, in OKLCh at the dominant's hue. Cd is the dominant's chroma when
//    vivid, 0 when neutral or invalid (so those schemes are grey):
//
//                  dark                        light
//    base          L 0.20, C min(.35Cd, .04)   L 0.955, C min(.25Cd, .03)
//    text          L 0.98, C min(.10Cd, .01)   L 0.22,  C min(.20Cd, .03)
//    secondaryText L 0.82, C min(.20Cd, .03)   L 0.40,  C min(.30Cd, .04)
//    band L        0.20 (the base) to 0.40     0.84 to 0.955 (the base)
//    band C        at most 0.10                at most 0.06
//    wash          L 0.45, C min(1.8Cd, .16)   L 0.74,  C min(1.8Cd, .14)
//    washTopAlpha  cap 0.45                    cap 0.30
//
//    The wash boosts the dominant's chroma by 1.8 (kWashChromaBoost), as
//    most covers' dominant is muted. washFloorAlpha = 0.6 x washTopAlpha. A
//    neutral or invalid palette halves washTopAlpha after the wash contrast
//    step below.
//    The band starts at the base: a dark cover in the dark scheme maps to a
//    faint glow just above the base, never a halo darker than it, and a white
//    cover in the light scheme fades into the base.
//
// Contrast rule: hero text
// The Hero view maps its blurred backdrop into the band (any hue, chroma up
// to the cap), fades it over the base, and keeps its text out of the cover's
// shadow beyond kShadowAllowance. So the colours that can sit behind the text
// are, and the text is checked against all of them (WCAG 2.x contrast):
// - the base;
// - each band edge (bandLMin, bandLMax) in grey and at the chroma cap, every
//   5 degrees of hue (luminance is close to linear in chroma over 0..cap at
//   a fixed L and hue, so the two ends bound what lies between);
// - 25/50/75% sRGB mixes of opposite hues at the cap, at both edges;
// - each band edge colour over the base at 25/50/75%;
// - light scheme only: all of the above darkened by black at
//   kShadowAllowance (the edge of the cover shadow). In the dark scheme a
//   black shadow only raises the contrast of light text.
// text must reach 7:1 and secondaryText 4.5:1. With the constants above both
// already do at every hue (worst about 8.3 and 5.0 dark, 9.4 and 4.9 light
// with the shadow). Should one ever fall short, its L moves away from the
// band in steps of 0.01, at most 30 steps. No scrim is needed anywhere.
//
// Contrast rule: wash
// The wash, SourceOver at washTopAlpha, over four references: #FFFFFF and
// #F0F0F0 (light), #1E1E1E and #2A2A2A (dark). On each washed reference
// labelColor (black at 0.85, or white at 0.85) must reach 7:1, and
// secondaryLabelColor (black at 0.50, or white at 0.55) must keep at least 85%
// of the contrast it has on the plain reference. washTopAlpha starts at the
// cap and steps down by 0.01 until both hold (0 always does).
//
// Composites are sRGB-space SourceOver (over), as Core Graphics composites.
// Luminance decodes with the sRGB threshold 0.04045; WCAG 2.x prints
// 0.03928, which gives the same result for every 8-bit value.
namespace palette {
// All colours are sRGB, components 0..1, opaque.
struct Scheme {
    Rgba base;                                              // hero background, opaque
    Rgba text, secondaryText;                               // hero title; artist and album
    double bandLMin = 0, bandLMax = 0, bandChromaMax = 0;  // OKLab band; the base's L is one end of it
    Rgba wash;                                              // SimPlaylist group wash, SourceOver
    double washTopAlpha = 0, washFloorAlpha = 0;
};
struct Palette {
    bool valid = false;                                    // false: no pixels, or fewer than 16 samples kept
    bool vivid = false;                                    // the art has colour (analysis step 2)
    Rgba dominant{0.5, 0.5, 0.5};                           // invalid: (0.5, 0.5, 0.5)
    Scheme dark, light;                                    // always filled; neutral and invalid palettes get grey schemes
};

inline constexpr int kSampleSide = 32;                     // a platform that scales the cover first scales it to this
inline constexpr double kShadowAllowance = 0.04;           // black over the light hero where text may sit
Palette paletteFromPixels(const std::uint8_t* rgba, int width, int height, std::size_t bytesPerRow, bool premultiplied);
Palette paletteOf(const Image& image);                     // invalid if it has fewer bytes than its size needs

void toOKLCh(Rgba c, double* L, double* C, double* hDegrees);   // L 0..1, C >= 0, 0 <= h < 360; any output may be null
Rgba fromOKLCh(double L, double C, double hDegrees);        // gamut-mapped: at a fixed L (clamped to 0..1) and h, C is bisected 16 times
Rgba over(Rgba top, double alpha, Rgba under);                // sRGB-space SourceOver, alpha clamped to 0..1
double clamp01(double x);                                  // NaN is 0

// One scheme's constants, the table above. SimPlaylist's glow follows the same rules. The band's base end is the base's
// own L, so the two can't disagree.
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
inline constexpr double kWashChromaBoost = 1.8;
bool washReadable(Rgba wash, double alpha, bool light);     // the wash contrast rule, at one alpha
}
JL_END
