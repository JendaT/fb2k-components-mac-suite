//
//  HeroBackdrop.h
//
//  The Hero view's backdrop: the cover blurred, tone-mapped into the scheme's
//  OKLab band, with a radial fade baked into its alpha. Made once per track
//  and appearance (dark and light), off main, from the 256 px thumbnail; the
//  view scales it up behind the cover over the scheme's base.
//
//  Steps, on a 64x64 sRGB RGBA8 premultiplied-last bitmap:
//  1. The platform fills it with the scheme's base, then draws the image
//     aspect-fill (backdropImageRect) with high interpolation, so a transparent
//     cover takes the base colour and every pixel is opaque. The rest is
//     makeBackdrop, which reads it back as straight floats.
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
//  No state, safe on any thread, deterministic for the same input and binary.
//  Tested by tests/HeroBackdropTests.cpp.
//

#pragma once

#include "common/ArtPalette.h"

JL_COMPONENT_BEGIN(album_art)

inline constexpr int kBackdropSide = 64;
inline constexpr std::size_t kBackdropBytes = std::size_t(kBackdropSide) * kBackdropSide * 4;
inline constexpr int kBackdropBlurRadius = 4;
inline constexpr int kBackdropBlurPasses = 3;
inline constexpr double kBackdropFullAlphaRadius = 0.35;
inline constexpr double kBackdropChromaGain = 1.15;

// 1 for r <= 0.35, a smoothstep down to 0 at r = 1, 0 beyond. Never rises with r.
double backdropFadeAlpha(double r);

// Where an image of this size goes in the bitmap: it covers it, centred.
Rect backdropImageRect(double imageWidth, double imageHeight);

// Steps 2 to 4, in place. rgba is the bitmap with the cover drawn, rows without
// padding; one shorter than kBackdropBytes stays as it is.
void makeBackdrop(std::span<std::uint8_t> rgba, const palette::Scheme& scheme);

JL_COMPONENT_END
