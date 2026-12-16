//
//  ArtWash.h
//  foo_simplaylist_mac
//
//  Album colours (P13 S1, experimental, off by default): the wash an album group is tinted with and the glow around its
//  cover, taken from its cover by Core/ArtPalette.h, a copy of Album Art's unit (D398).
//
//  - The colours are worked out once per decoded cover, off main, in ArtImage.mm's artDecode (washFromImage), and only
//    while the option is on (washWanted). They ride on the decoded NSImage as an associated object, so they live and die
//    with the image: the cache's budget evictions, clearCache and recheck invalidations need nothing of their own, and
//    the view needs no new data-source call. A hit and a miss decode the same bytes, so they get the same colours.
//  - attachWash only before the image is handed to anyone else (the decode's own thread); washOf and glowImageOf on main,
//    from the draw. A placeholder, an invalid palette (a cover with too few opaque pixels) or a cover decoded while the
//    option was off has none.
//  - washWanted is one relaxed atomic: with the option off, artDecode pays one load and nothing else. The cache sets it
//    from the stored key when it is created, and from the stored key again on every SettingsChanged it hears, panel or
//    none (followWashWanted: on the way on it clears the memory cache once, so covers come back with washes).
//
//  Colours are sRGB: the dark scheme's for a dark drawing appearance, the light one's otherwise. Each scheme has:
//  - the wash: 72% of the palette's topAlpha and 55% of its floorAlpha (its wash contrast rule keeps labels readable over both);
//  - the glow: 4 x 4 cells, row-major from the cover's top-left. Each is the alpha-weighted mean colour of its
//    quarter-by-quarter block of the cover (from the 32 x 32 sample the palette reads, one draw for both), moved to the
//    scheme's wash L with chroma min(1.8 x its own, the scheme's wash chroma cap) at its own hue. A cell with chroma
//    under 0.04, or with no pixel that has alpha, takes the wash colour;
//  - glowAlpha, the cells' alpha over the floor wash: it starts at 1 - (1 - topAlpha) / (1 - floorAlpha), where floor and
//    glow together make topAlpha, and steps down by 0.01 until every cell, at glowAlpha over the floor wash over the
//    scheme's references, passes the wash contrast rule (glowReadable). 0 if no step above 0 does.
//
//  The draw (SimPlaylistView.mm's fillWashOfCover): with the group's cover rect known (List and Rows), the band evenly at
//  floorAlpha, then the cells (glowImageOf), scaled smoothly to a square 4.5 times the cover's side centred on the cover,
//  through a radial smoothstep mask, at glowAlpha; with none (Grid's open block), topAlpha at the band's top falling to
//  floorAlpha.
//
//  Header-only, AppKit and the Objective-C runtime only, no SDK: the view includes it, and check_sdk_free compiles it
//  through the view.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include "ArtPalette.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace simplaylist::art {

inline constexpr int kGlowSide = 4;                       // cells a side
inline constexpr int kGlowCells = kGlowSide * kGlowSide;  // row-major from the cover's top-left
inline constexpr double kGlowMinChroma = 0.04;            // a greyer cell takes the wash colour
inline constexpr double kGlowAlphaStep = 0.01;

// sRGB, components 0..1.
struct GlowCell {
    CGFloat r = 0, g = 0, b = 0;
};

// sRGB, components 0..1; the alphas are SourceOver alphas.
struct WashColor {
    CGFloat r = 0, g = 0, b = 0;
    CGFloat topAlpha = 0, floorAlpha = 0;
    CGFloat glowAlpha = 0;      // the cells', over the floor wash
    GlowCell glow[kGlowCells];  // row-major from the cover's top-left
};

struct ArtWash {
    WashColor dark, light;

    const WashColor &forAppearance(bool darkAppearance) const { return darkAppearance ? dark : light; }
};

// The cover's quarter-by-quarter blocks: each one's alpha-weighted mean colour, where any of its pixels has alpha.
struct CoverCells {
    bool has[kGlowCells] = {};
    palette::RGB mean[kGlowCells];
};

// RGBA8, alpha last, straight or premultiplied, rows bytesPerRow apart, as ArtPalette.h's paletteFromPixels reads them.
// Block edges at whole quarters of each side, rounded down; a side under 4 pixels leaves some blocks empty.
inline CoverCells coverCellsFromPixels(const uint8_t *rgba, int width, int height, size_t bytesPerRow,
                                       bool premultiplied) {
    CoverCells cells;
    if (!rgba || width <= 0 || height <= 0 || bytesPerRow < (size_t)width * 4) return cells;
    for (int cy = 0; cy < kGlowSide; ++cy) {
        const int64_t y0 = (int64_t)height * cy / kGlowSide, y1 = (int64_t)height * (cy + 1) / kGlowSide;
        for (int cx = 0; cx < kGlowSide; ++cx) {
            const int64_t x0 = (int64_t)width * cx / kGlowSide, x1 = (int64_t)width * (cx + 1) / kGlowSide;
            // As paletteFromPixels sums: premultiplied and scaled by 255 x 255, one division at the end.
            uint64_t sr = 0, sg = 0, sb = 0, sa = 0;
            for (int64_t y = y0; y < y1; ++y) {
                const uint8_t *p = rgba + (size_t)y * bytesPerRow + (size_t)x0 * 4;
                for (int64_t x = x0; x < x1; ++x, p += 4) {
                    const uint64_t a = p[3];
                    const uint64_t scale = premultiplied ? 255 : a;
                    sr += p[0] * scale;
                    sg += p[1] * scale;
                    sb += p[2] * scale;
                    sa += a;
                }
            }
            if (sa == 0) continue;
            const int i = cy * kGlowSide + cx;
            const double d = 255.0 * (double)sa;
            cells.has[i] = true;
            cells.mean[i] = palette::RGB{std::min(1.0, sr / d), std::min(1.0, sg / d), std::min(1.0, sb / d)};
        }
    }
    return cells;
}

// The glow rule (the header comment): cell at glowAlpha over wash at floorAlpha over the scheme's references passes
// ArtPalette.h's wash contrast rule (washReadable: labels at 7:1, secondary labels at 85% of their plain contrast). Both
// layers SourceOver make one colour at 1 - (1 - glowAlpha) x (1 - floorAlpha), which is what the rule is asked about.
inline bool glowReadable(palette::RGB wash, double floorAlpha, palette::RGB cell, double glowAlpha, bool light) {
    const double f = palette::detail::clamp01(floorAlpha), g = palette::detail::clamp01(glowAlpha);
    const double alpha = 1 - (1 - g) * (1 - f);
    if (!(alpha > 0)) return palette::detail::washReadable(wash, 0, light);
    const double w = (1 - g) * f;
    const palette::RGB both{(g * cell.r + w * wash.r) / alpha, (g * cell.g + w * wash.g) / alpha,
                            (g * cell.b + w * wash.b) / alpha};
    return palette::detail::washReadable(both, alpha, light);
}

// A scheme's glowAlpha for its cells (the header comment): from 1 - (1 - top) / (1 - floor), down by 0.01 until every
// cell passes glowReadable; 0 if no step above 0 does, or with no wash.
inline double glowAlphaFor(const palette::Scheme &s, const palette::RGB cells[kGlowCells], bool light) {
    const double top = s.washTopAlpha, floor = s.washFloorAlpha;
    if (!(top > floor) || !(floor < 1)) return 0;
    const double start = 1 - (1 - top) / (1 - floor);
    for (int step = 0;; ++step) {
        const double alpha = start - kGlowAlphaStep * step;
        if (!(alpha > 0)) return 0;
        bool all = true;
        for (int i = 0; i < kGlowCells && all; ++i) all = glowReadable(s.wash, floor, cells[i], alpha, light);
        if (all) return alpha;
    }
}

namespace detail {

// The associations' keys: their addresses. An inline variable has one address in the whole binary.
inline const char kWashAssociation = 0;
inline const char kGlowImageDark = 0;
inline const char kGlowImageLight = 0;

// One cell's glow colour in a scheme (the header comment).
inline palette::RGB glowCellColour(const CoverCells &cells, int i, const palette::Scheme &s,
                                   const palette::detail::SchemeSpec &spec) {
    if (!cells.has[i]) return s.wash;
    double C = 0, h = 0;
    palette::toOKLCh(cells.mean[i], nullptr, &C, &h);
    if (C < kGlowMinChroma) return s.wash;
    return palette::fromOKLCh(spec.washL, std::min(palette::detail::kWashChromaBoost * C, spec.washCap), h);
}

inline WashColor washColorOf(palette::Scheme s, const CoverCells &cells, const palette::detail::SchemeSpec &spec) {
    // Reserve most of the color for the vicinity of the sleeve. Scale down
    // the palette's contrast-tested limits before deriving the residual glow.
    s.washTopAlpha *= 0.72;
    s.washFloorAlpha *= 0.55;
    WashColor c;
    c.r = (CGFloat)s.wash.r;
    c.g = (CGFloat)s.wash.g;
    c.b = (CGFloat)s.wash.b;
    c.topAlpha = (CGFloat)s.washTopAlpha;
    c.floorAlpha = (CGFloat)s.washFloorAlpha;
    palette::RGB glow[kGlowCells];
    for (int i = 0; i < kGlowCells; ++i) {
        glow[i] = glowCellColour(cells, i, s, spec);
        c.glow[i] = GlowCell{(CGFloat)glow[i].r, (CGFloat)glow[i].g, (CGFloat)glow[i].b};
    }
    c.glowAlpha = (CGFloat)glowAlphaFor(s, glow, spec.light);
    return c;
}

inline std::atomic<bool> &washWantedFlag() {
    static std::atomic<bool> wanted{false};
    return wanted;
}

}  // namespace detail

// The palette's two washes with their glows, from the cells of the pixels it was taken from. For a valid palette: an
// invalid one has nothing worth drawing, and the caller attaches none.
inline ArtWash washFromPalette(const palette::Palette &p, const CoverCells &cells) {
    ArtWash wash;
    wash.dark = detail::washColorOf(p.dark, cells, palette::detail::kDarkSpec);
    wash.light = detail::washColorOf(p.light, cells, palette::detail::kLightSpec);
    return wash;
}

// The image's washes: one 32 x 32 draw, as paletteFromImage draws it, gives both the palette (paletteFromPixels on it is
// paletteFromImage, bit for bit) and the cells. False, and out untouched, for a null image or an invalid palette.
inline bool washFromImage(CGImageRef image, ArtWash *out) {
    if (!image) return false;
    const int side = palette::kSampleSide;
    const size_t bytesPerRow = (size_t)side * 4;
    std::vector<uint8_t> pixels(bytesPerRow * (size_t)side, 0);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return false;
    // The default byte order (none given) lays each pixel out as R, G, B, A.
    CGContextRef context = CGBitmapContextCreate(pixels.data(), (size_t)side, (size_t)side, 8, bytesPerRow, srgb,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(srgb);
    if (!context) return false;
    CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
    CGContextSetBlendMode(context, kCGBlendModeCopy);
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image);
    CGContextRelease(context);
    // Row 0 of the bitmap is the image's top, so the cells run from the cover's top-left.
    const palette::Palette p = palette::paletteFromPixels(pixels.data(), side, side, bytesPerRow, true);
    if (!p.valid) return false;
    if (out) *out = washFromPalette(p, coverCellsFromPixels(pixels.data(), side, side, bytesPerRow, true));
    return true;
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
    const WashColor &colour = wash.forAppearance(darkAppearance);
    uint8_t bytes[kGlowCells * 4];
    for (int i = 0; i < kGlowCells; ++i) {
        const GlowCell &c = colour.glow[i];
        bytes[i * 4 + 0] = (uint8_t)std::lround(palette::detail::clamp01(c.r) * 255);
        bytes[i * 4 + 1] = (uint8_t)std::lround(palette::detail::clamp01(c.g) * 255);
        bytes[i * 4 + 2] = (uint8_t)std::lround(palette::detail::clamp01(c.b) * 255);
        bytes[i * 4 + 3] = 255;
    }
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!srgb) return nullptr;
    CGContextRef context = CGBitmapContextCreate(bytes, kGlowSide, kGlowSide, 8, kGlowSide * 4, srgb,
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

// Whether a decode works the wash out. Relaxed: a decode that reads the old value gives a cover with or without a wash,
// and the clear that follows a flip to on drops whatever was decoded before it.
inline void setWashWanted(bool wanted) {
    detail::washWantedFlag().store(wanted, std::memory_order_relaxed);
}

inline bool washWanted() {
    return detail::washWantedFlag().load(std::memory_order_relaxed);
}

// The settings path's follow (AlbumArtCache, on main): sets the flag to the stored option, and says whether this turned
// it on, the one time per turn on that the caller clears the memory cache. On again, or off, asks for nothing.
inline bool followWashWanted(bool wanted) {
    const bool was = detail::washWantedFlag().exchange(wanted, std::memory_order_relaxed);
    return wanted && !was;
}

}  // namespace simplaylist::art
