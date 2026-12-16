//
//  ArtWashTests.mm
//  foo_simplaylist_mac
//
//  Album colors' glow (P13 S1, Core/ArtWash.h): the cover's 4 x 4 cells (alpha-weighted block means, straight and
//  premultiplied, partial and empty blocks), the glow rule (glowReadable) against the rule written out again over a sweep
//  of wash and cell colours, glowAlpha (a flat cover's starts where floor and glow make the top; every hue pair's is the
//  highest step that passes, the worst-case pair included), washFromImage (the palette paletteFromImage gives, bit for
//  bit, and the cells in the cover's own order, a grey cell taking the wash colour), and glowImageOf (made once per
//  appearance, kept on the image, its pixels the cells, top row first).
//
// TEST_FRAMEWORKS: AppKit CoreGraphics

#import <Cocoa/Cocoa.h>
#import "../src/Core/ArtWash.h"
#import "TestHarness.h"

#include <cmath>
#include <cstdio>
#include <vector>

using namespace simplaylist::art;
namespace palette = simplaylist::palette;

namespace {

struct Pixel {
    uint8_t r, g, b, a;
};

// side x side straight RGBA8, rows top first, each quadrant its own colour: top-left, top-right, bottom-left,
// bottom-right.
std::vector<uint8_t> quadrants(int side, Pixel tl, Pixel tr, Pixel bl, Pixel br) {
    std::vector<uint8_t> bytes((size_t)side * side * 4);
    for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
            const Pixel p = y < side / 2 ? (x < side / 2 ? tl : tr) : (x < side / 2 ? bl : br);
            uint8_t *q = bytes.data() + ((size_t)y * side + x) * 4;
            q[0] = p.r;
            q[1] = p.g;
            q[2] = p.b;
            q[3] = p.a;
        }
    }
    return bytes;
}

// An opaque sRGB image of straight RGBA8 bytes, rows top first. The caller releases it.
CGImageRef imageOf(const std::vector<uint8_t> &bytes, int width, int height) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CFDataRef data = CFDataCreate(nullptr, bytes.data(), (CFIndex)bytes.size());
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, srgb,
                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, nullptr, false,
                                     kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CFRelease(data);
    CGColorSpaceRelease(srgb);
    return image;
}

bool sameRGB(palette::RGB a, palette::RGB b) {
    return a.r == b.r && a.g == b.g && a.b == b.b;
}

bool nearRGB(palette::RGB a, palette::RGB b, double tolerance) {
    return std::fabs(a.r - b.r) <= tolerance && std::fabs(a.g - b.g) <= tolerance && std::fabs(a.b - b.b) <= tolerance;
}

palette::RGB rgbOf(const GlowCell &c) {
    return palette::RGB{c.r, c.g, c.b};
}

palette::RGB rgbOf(const WashColor &c) {
    return palette::RGB{c.r, c.g, c.b};
}

double hueDistance(double a, double b) {
    const double d = std::fabs(a - b);
    return std::min(d, 360 - d);
}

// A scheme's wash as makeScheme makes it: at L and chroma, the highest alpha to the cap that the wash rule passes, the
// floor 0.6 of it.
palette::Scheme schemeAt(const palette::detail::SchemeSpec &spec, double C, double h) {
    palette::Scheme s;
    s.wash = palette::fromOKLCh(spec.washL, C, h);
    int percent = spec.washAlphaCapPercent;
    while (percent > 0 && !palette::detail::washReadable(s.wash, percent / 100.0, spec.light)) --percent;
    s.washTopAlpha = percent / 100.0;
    s.washFloorAlpha = 0.6 * s.washTopAlpha;
    return s;
}

double startOf(const palette::Scheme &s) {
    return 1 - (1 - s.washTopAlpha) / (1 - s.washFloorAlpha);
}

// The glow rule from ArtWash.h's header comment, written out again: the cell at glowAlpha over the wash at floorAlpha
// over each of the scheme's two references, labels at 7:1 and secondary labels at 85% of their plain contrast.
bool glowHolds(palette::RGB wash, double floorAlpha, palette::RGB cell, double glowAlpha, bool light) {
    const palette::RGB ink = light ? palette::RGB{0, 0, 0} : palette::RGB{1, 1, 1};
    const palette::RGB refs[2] = {light ? palette::RGB{1, 1, 1} : palette::RGB{30 / 255.0, 30 / 255.0, 30 / 255.0},
                                  light ? palette::RGB{240 / 255.0, 240 / 255.0, 240 / 255.0}
                                        : palette::RGB{42 / 255.0, 42 / 255.0, 42 / 255.0}};
    const double secondaryAlpha = light ? 0.50 : 0.55;
    for (const palette::RGB &ref : refs) {
        const palette::RGB bg = palette::over(cell, glowAlpha, palette::over(wash, floorAlpha, ref));
        if (palette::contrastRatio(palette::over(ink, 0.85, bg), bg) < 7.0) return false;
        const double plain = palette::contrastRatio(palette::over(ink, secondaryAlpha, ref), ref);
        if (palette::contrastRatio(palette::over(ink, secondaryAlpha, bg), bg) < 0.85 * plain) return false;
    }
    return true;
}

void testCells() {
    g_context = "cells";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, yellow{240, 220, 60, 255};
    std::vector<uint8_t> four = quadrants(32, red, green, blue, yellow);
    const CoverCells cells = coverCellsFromPixels(four.data(), 32, 32, 32 * 4, false);
    const Pixel want[4] = {red, green, blue, yellow};
    bool all = true;
    for (int i = 0; i < kGlowCells; i++) {
        const int quadrant = (i / kGlowSide < 2 ? 0 : 2) + (i % kGlowSide < 2 ? 0 : 1);
        const Pixel &p = want[quadrant];
        all = all && cells.has[i] &&
              sameRGB(cells.mean[i], palette::RGB{p.r / 255.0, p.g / 255.0, p.b / 255.0});
    }
    CHECK(all, "each cell its quarter-by-quarter block's colour, row-major from the top-left");

    // Alpha-weighted: the clear pixels' colour counts for nothing; premultiplied gives what straight does.
    std::vector<uint8_t> mixed = quadrants(32, red, red, red, red);
    for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x += 2) {
            uint8_t *q = mixed.data() + ((size_t)y * 32 + x) * 4;
            q[0] = 0, q[1] = 0, q[2] = 255, q[3] = 0;  // clear blue in cell 0
        }
    }
    const CoverCells weighted = coverCellsFromPixels(mixed.data(), 32, 32, 32 * 4, false);
    CHECK(weighted.has[0] && sameRGB(weighted.mean[0], palette::RGB{220 / 255.0, 40 / 255.0, 40 / 255.0}),
          "clear pixels weigh nothing");
    std::vector<uint8_t> half = quadrants(32, Pixel{200, 100, 50, 128}, red, red, red);
    std::vector<uint8_t> halfPremultiplied = half;
    for (size_t i = 0; i < halfPremultiplied.size(); i += 4) {
        for (int c = 0; c < 3; c++) {
            halfPremultiplied[i + c] = (uint8_t)std::lround(half[i + c] * half[i + 3] / 255.0);
        }
    }
    const CoverCells straight = coverCellsFromPixels(half.data(), 32, 32, 32 * 4, false);
    const CoverCells premultiplied = coverCellsFromPixels(halfPremultiplied.data(), 32, 32, 32 * 4, true);
    CHECK(straight.has[0] && premultiplied.has[0] && nearRGB(straight.mean[0], premultiplied.mean[0], 0.004),
          "premultiplied input gives what straight does");

    // A clear block has no colour; a side under 4 pixels leaves blocks empty; bad input has none.
    std::vector<uint8_t> clear = quadrants(32, Pixel{10, 200, 10, 0}, red, red, red);
    const CoverCells holes = coverCellsFromPixels(clear.data(), 32, 32, 32 * 4, false);
    CHECK(!holes.has[0] && !holes.has[5] && holes.has[2] && holes.has[15], "a clear block has none");
    std::vector<uint8_t> tiny = quadrants(3, red, red, red, red);
    const CoverCells three = coverCellsFromPixels(tiny.data(), 3, 3, 3 * 4, false);
    CHECK(!three.has[0] && three.has[5] && three.has[15], "a 3 x 3 image: the first quarter of each side is empty");
    std::vector<uint8_t> wide = quadrants(10, red, red, red, red);
    const CoverCells ten = coverCellsFromPixels(wide.data(), 10, 6, 10 * 4, false);
    bool tenAll = true;
    for (int i = 0; i < kGlowCells; i++) tenAll = tenAll && ten.has[i];
    CHECK(tenAll, "10 x 6: every block has pixels");
    const CoverCells none = coverCellsFromPixels(nullptr, 32, 32, 128, false);
    const CoverCells shortRows = coverCellsFromPixels(four.data(), 32, 32, 127, false);
    bool empty = true;
    for (int i = 0; i < kGlowCells; i++) empty = empty && !none.has[i] && !shortRows.has[i];
    CHECK(empty, "null pixels or rows shorter than the width: no cells");
}

void testGlowRule() {
    g_context = "glow rule";
    int checked = 0, disagree = 0, zeroDisagree = 0;
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const palette::detail::SchemeSpec &spec = light ? palette::detail::kLightSpec : palette::detail::kDarkSpec;
        for (int wh = 0; wh < 360; wh += 30) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, wh);
            for (int ch = 0; ch < 360; ch += 30) {
                for (double cellL : {spec.washL, 0.2, 0.95}) {
                    const palette::RGB cell = palette::fromOKLCh(cellL, spec.washCap, ch);
                    for (double g = 0; g <= 1.0001; g += 0.05) {
                        ++checked;
                        if (glowReadable(s.wash, s.washFloorAlpha, cell, g, light) !=
                            glowHolds(s.wash, s.washFloorAlpha, cell, g, light))
                            ++disagree;
                    }
                    if (glowReadable(s.wash, s.washFloorAlpha, cell, 0, light) !=
                        palette::detail::washReadable(s.wash, s.washFloorAlpha, light))
                        ++zeroDisagree;
                }
            }
        }
    }
    CHECK(checked > 10000, "the fixture: a wide sweep");
    CHECK_EQ(disagree, 0, "glowReadable is the rule written out again, over the floor wash, both schemes");
    CHECK_EQ(zeroDisagree, 0, "at glowAlpha 0 it is the wash rule at the floor");
    CHECK(glowReadable(palette::RGB{1, 0, 0}, 0, palette::RGB{0, 0, 1}, 0, true), "nothing over the references passes");
    CHECK(!glowReadable(palette::RGB{0, 0, 0}, 0.3, palette::RGB{0.1, 0.1, 0.1}, 0.9, true),
          "a near-black glow over the light references fails");
    CHECK(!glowReadable(palette::RGB{0.5, 0.5, 0.5}, 0.3, palette::RGB{1, 1, 1}, 0.9, false),
          "a white glow over the dark references fails");
}

void testGlowAlpha() {
    g_context = "glow alpha";
    // A flat cover: every cell the wash's colour, so floor and glow together make the top, which passes.
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const palette::detail::SchemeSpec &spec = light ? palette::detail::kLightSpec : palette::detail::kDarkSpec;
        bool flatAtStart = true;
        for (int h = 0; h < 360; h += 15) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, h);
            palette::RGB cells[kGlowCells];
            for (palette::RGB &c : cells) c = s.wash;
            flatAtStart = flatAtStart && std::fabs(glowAlphaFor(s, cells, light) - startOf(s)) < 1e-12;
        }
        CHECK(flatAtStart, light ? "light: a flat cover's glow starts and stays where floor and glow make the top"
                                 : "dark: a flat cover's glow starts and stays where floor and glow make the top");
    }
    palette::Scheme none;
    palette::RGB greys[kGlowCells];
    CHECK_DOUBLE_EQ(glowAlphaFor(none, greys, false), 0.0, "no wash, no glow");

    // Every pair of wash hue and cell hue, every 15 degrees, one odd cell among the wash's: the highest step that passes.
    int pairs = 0, binding = 0, notHighest = 0, failing = 0;
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const palette::detail::SchemeSpec &spec = light ? palette::detail::kLightSpec : palette::detail::kDarkSpec;
        for (int wh = 0; wh < 360; wh += 15) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, wh);
            const double start = startOf(s);
            for (int ch = 0; ch < 360; ch += 15) {
                palette::RGB cells[kGlowCells];
                for (palette::RGB &c : cells) c = s.wash;
                cells[6] = palette::fromOKLCh(spec.washL, spec.washCap, ch);
                const double g = glowAlphaFor(s, cells, light);
                ++pairs;
                if (g < start - 1e-12) ++binding;
                if (!glowHolds(s.wash, s.washFloorAlpha, cells[6], g, light)) ++failing;
                const double up = g + kGlowAlphaStep;
                if (up <= start + 1e-12 && glowHolds(s.wash, s.washFloorAlpha, cells[6], up, light)) ++notHighest;
            }
        }
    }
    CHECK_EQ(pairs, 2 * 24 * 24, "the fixture: 24 x 24 hue pairs, both schemes");
    CHECK_EQ(failing, 0, "every pair's glow passes the rule");
    CHECK_EQ(notHighest, 0, "and is the highest step that does");
    CHECK(binding > 0, "some pairs step down from the start");
    printf("  hue pairs that step down from the start: %d of %d\n", binding, pairs);

    // The worst-case pair: a dark wash at hue 195 (teal, which sRGB holds only at low chroma at L 0.45) with a green cell
    // at hue 150, lighter than the wash at the same L, so white labels lose contrast first.
    const palette::Scheme teal = schemeAt(palette::detail::kDarkSpec, palette::detail::kDarkSpec.washCap, 195);
    palette::RGB cells[kGlowCells];
    for (palette::RGB &c : cells) c = teal.wash;
    cells[0] = palette::fromOKLCh(palette::detail::kDarkSpec.washL, palette::detail::kDarkSpec.washCap, 150);
    const double start = startOf(teal), worst = glowAlphaFor(teal, cells, false);
    CHECK(!glowReadable(teal.wash, teal.washFloorAlpha, cells[0], start, false), "worst pair: the start fails");
    CHECK(worst < start && worst > 0, "worst pair: the glow steps down, and not to 0");
    CHECK(glowReadable(teal.wash, teal.washFloorAlpha, cells[0], worst, false) &&
              !glowReadable(teal.wash, teal.washFloorAlpha, cells[0], worst + kGlowAlphaStep, false),
          "worst pair: the highest step that passes");
    CHECK(std::fabs(std::round((start - worst) / kGlowAlphaStep) * kGlowAlphaStep - (start - worst)) < 1e-9,
          "worst pair: whole steps of 0.01 down from the start");
    printf("  worst pair (dark, wash 195, cell 150): glow %.4f, start %.4f\n", worst, start);
}

void testWashFromImage() {
    g_context = "wash from image";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, grey{128, 128, 128, 255};
    std::vector<uint8_t> bytes = quadrants(64, red, green, blue, grey);
    CGImageRef image = imageOf(bytes, 64, 64);
    ArtWash wash;
    CHECK(washFromImage(image, &wash), "a coloured cover has a wash");
    const palette::Palette p = palette::paletteFromImage(image);
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const WashColor &c = light ? wash.light : wash.dark;
        palette::Scheme s = light ? p.light : p.dark;
        s.washTopAlpha *= 0.72;
        s.washFloorAlpha *= 0.55;
        const palette::detail::SchemeSpec &spec = light ? palette::detail::kLightSpec : palette::detail::kDarkSpec;
        const char *name = light ? "light" : "dark";
        char what[128];
        snprintf(what, sizeof what, "%s: palette hue, reduced top and floor alpha", name);
        CHECK(sameRGB(rgbOf(c), s.wash) && c.topAlpha == s.washTopAlpha && c.floorAlpha == s.washFloorAlpha, what);
        // Cell 0 is the cover's top-left (red), 3 its top-right (green), 12 its bottom-left (blue), 15 its bottom-right.
        double h0 = 0, h3 = 0, h12 = 0, L0 = 0, C0 = 0;
        palette::toOKLCh(rgbOf(c.glow[0]), &L0, &C0, &h0);
        palette::toOKLCh(rgbOf(c.glow[3]), nullptr, nullptr, &h3);
        palette::toOKLCh(rgbOf(c.glow[12]), nullptr, nullptr, &h12);
        double redH = 0, greenH = 0, blueH = 0, redC = 0;
        palette::toOKLCh(palette::RGB{220 / 255.0, 40 / 255.0, 40 / 255.0}, nullptr, &redC, &redH);
        palette::toOKLCh(palette::RGB{40 / 255.0, 180 / 255.0, 60 / 255.0}, nullptr, nullptr, &greenH);
        palette::toOKLCh(palette::RGB{30 / 255.0, 60 / 255.0, 200 / 255.0}, nullptr, nullptr, &blueH);
        snprintf(what, sizeof what, "%s: cells in the cover's order, each at its own hue", name);
        CHECK(hueDistance(h0, redH) < 4 && hueDistance(h3, greenH) < 4 && hueDistance(h12, blueH) < 4, what);
        snprintf(what, sizeof what, "%s: a cell at the wash's L, chroma boosted to the cap", name);
        CHECK(std::fabs(L0 - spec.washL) < 1e-3 &&
                  std::fabs(C0 - std::min(spec.washCap, palette::detail::kWashChromaBoost * redC)) < 2e-3,
              what);
        snprintf(what, sizeof what, "%s: a grey cell takes the wash's colour", name);
        CHECK(sameRGB(rgbOf(c.glow[15]), s.wash) && sameRGB(rgbOf(c.glow[10]), s.wash), what);
        palette::RGB glow[kGlowCells];
        for (int i = 0; i < kGlowCells; i++) glow[i] = rgbOf(c.glow[i]);
        snprintf(what, sizeof what, "%s: glowAlpha as glowAlphaFor gives, within the start", name);
        CHECK(c.glowAlpha == glowAlphaFor(s, glow, light) && c.glowAlpha > 0 && c.glowAlpha <= startOf(s) + 1e-12, what);
    }
    CGImageRelease(image);

    // A flat cover: every cell the wash's colour, near enough (its one sample against the palette's dominant).
    std::vector<uint8_t> flat = quadrants(32, red, red, red, red);
    CGImageRef flatImage = imageOf(flat, 32, 32);
    ArtWash flatWash;
    CHECK(washFromImage(flatImage, &flatWash), "a flat cover has a wash");
    CHECK(nearRGB(rgbOf(flatWash.dark.glow[5]), rgbOf(flatWash.dark), 0.01) &&
              nearRGB(rgbOf(flatWash.light.glow[5]), rgbOf(flatWash.light), 0.01),
          "a flat cover's cells are its wash's colour");
    CGImageRelease(flatImage);

    ArtWash untouched;
    untouched.dark.topAlpha = 0.5;
    CHECK(!washFromImage(nullptr, &untouched) && untouched.dark.topAlpha == 0.5, "null: none, out untouched");
    std::vector<uint8_t> speck((size_t)64 * 64 * 4, 0);
    CFDataRef data = CFDataCreate(nullptr, speck.data(), (CFIndex)speck.size());
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef clearImage = CGImageCreate(64, 64, 8, 32, 64 * 4, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                                          provider, nullptr, false, kCGRenderingIntentDefault);
    CHECK(!washFromImage(clearImage, &untouched) && untouched.dark.topAlpha == 0.5, "a clear cover: an invalid palette, none");
    CGImageRelease(clearImage);
    CGColorSpaceRelease(srgb);
    CGDataProviderRelease(provider);
    CFRelease(data);
}

void testGlowImage() {
    g_context = "glow image";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, yellow{240, 220, 60, 255};
    std::vector<uint8_t> bytes = quadrants(64, red, green, blue, yellow);
    CGImageRef cg = imageOf(bytes, 64, 64);
    NSImage *image = [[NSImage alloc] initWithCGImage:cg size:NSMakeSize(64, 64)];
    ArtWash wash;
    CHECK(washFromImage(cg, &wash), "the fixture: a wash");
    CGImageRelease(cg);
    CHECK(glowImageOf(image, true) == nullptr, "no wash attached: no image");
    attachWash(image, wash);
    CGImageRef dark = glowImageOf(image, true);
    CGImageRef light = glowImageOf(image, false);
    CHECK(dark && light && dark != light, "one image per appearance");
    CHECK(glowImageOf(image, true) == dark && glowImageOf(image, false) == light, "made once, kept on the image");
    CHECK(glowImageOf(nil, true) == nullptr, "nil: none");
    if (!dark) return;
    CHECK(CGImageGetWidth(dark) == 4 && CGImageGetHeight(dark) == 4, "4 x 4");
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(dark));
    const uint8_t *p = CFDataGetBytePtr(data);
    const size_t row = CGImageGetBytesPerRow(dark);
    bool same = true;
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            const GlowCell &c = wash.dark.glow[y * 4 + x];
            const uint8_t *q = p + (size_t)y * row + (size_t)x * 4;
            same = same && q[0] == (uint8_t)std::lround(c.r * 255) && q[1] == (uint8_t)std::lround(c.g * 255) &&
                   q[2] == (uint8_t)std::lround(c.b * 255);
        }
    }
    CFRelease(data);
    CHECK(same, "its pixels the dark cells, top row first");
}

}  // namespace

int main() {
    @autoreleasepool {
        testCells();
        testGlowRule();
        testGlowAlpha();
        testWashFromImage();
        testGlowImage();
    }
    TEST_MAIN_END();
}
