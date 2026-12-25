//
//  ArtWashTests.cpp
//  foo_simplaylist_mac
//
//  Album colors' glow (P13 S1, ArtWash.h): the cover's 4 x 4 cells (alpha-weighted block means, straight and
//  premultiplied, partial and empty blocks), the glow rule (glowReadable) against the rule written out again over a sweep
//  of wash and cell colours, glowAlpha (a flat cover's starts where floor and glow make the top; every hue pair's is the
//  highest step that passes, the worst-case pair included), a cover's washes from its pixels, and the glow's own pixels.
//

#include "TestHarness.h"
#include "simplaylist/ArtWash.h"

#include <cmath>
#include <cstdio>
#include <vector>

using namespace jl::simplaylist::art;
namespace palette = jl::palette;
using jl::Rgba;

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

bool sameRGB(Rgba a, Rgba b) {
    return a.r == b.r && a.g == b.g && a.b == b.b;
}

bool nearRGB(Rgba a, Rgba b, double tolerance) {
    return std::fabs(a.r - b.r) <= tolerance && std::fabs(a.g - b.g) <= tolerance && std::fabs(a.b - b.b) <= tolerance;
}

Rgba rgbOf(const GlowCell &c) {
    return Rgba{c.r, c.g, c.b};
}

Rgba rgbOf(const WashColor &c) {
    return Rgba{c.r, c.g, c.b};
}

// A scheme's wash as makeScheme makes it: at L and chroma, the highest alpha to the cap that the wash rule passes, the
// floor 0.6 of it.
palette::Scheme schemeAt(const palette::SchemeSpec &spec, double C, double h) {
    palette::Scheme s;
    s.wash = palette::fromOKLCh(spec.washL, C, h);
    int percent = spec.washAlphaCapPercent;
    while (percent > 0 && !palette::washReadable(s.wash, percent / 100.0, spec.light)) --percent;
    s.washTopAlpha = percent / 100.0;
    s.washFloorAlpha = 0.6 * s.washTopAlpha;
    return s;
}

double startOf(const palette::Scheme &s) {
    return 1 - (1 - s.washTopAlpha) / (1 - s.washFloorAlpha);
}

// The glow rule from ArtWash.h's header comment, written out again: the cell at glowAlpha over the wash at floorAlpha
// over each of the scheme's two references, labels at 7:1 and secondary labels at 85% of their plain contrast.
bool glowHolds(Rgba wash, double floorAlpha, Rgba cell, double glowAlpha, bool light) {
    const Rgba ink = light ? Rgba{0, 0, 0} : Rgba{1, 1, 1};
    const Rgba refs[2] = {light ? Rgba{1, 1, 1} : Rgba{30 / 255.0, 30 / 255.0, 30 / 255.0},
                                  light ? Rgba{240 / 255.0, 240 / 255.0, 240 / 255.0}
                                        : Rgba{42 / 255.0, 42 / 255.0, 42 / 255.0}};
    const double secondaryAlpha = light ? 0.50 : 0.55;
    for (const Rgba &ref : refs) {
        const Rgba bg = palette::over(cell, glowAlpha, palette::over(wash, floorAlpha, ref));
        if (jl::contrast(palette::over(ink, 0.85, bg), bg) < 7.0) return false;
        const double plain = jl::contrast(palette::over(ink, secondaryAlpha, ref), ref);
        if (jl::contrast(palette::over(ink, secondaryAlpha, bg), bg) < 0.85 * plain) return false;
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
              sameRGB(cells.mean[i], Rgba{p.r / 255.0, p.g / 255.0, p.b / 255.0});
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
    CHECK(weighted.has[0] && sameRGB(weighted.mean[0], Rgba{220 / 255.0, 40 / 255.0, 40 / 255.0}),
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
        const palette::SchemeSpec &spec = light ? palette::kLightSpec : palette::kDarkSpec;
        for (int wh = 0; wh < 360; wh += 30) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, wh);
            for (int ch = 0; ch < 360; ch += 30) {
                for (double cellL : {spec.washL, 0.2, 0.95}) {
                    const Rgba cell = palette::fromOKLCh(cellL, spec.washCap, ch);
                    for (double g = 0; g <= 1.0001; g += 0.05) {
                        ++checked;
                        if (glowReadable(s.wash, s.washFloorAlpha, cell, g, light) !=
                            glowHolds(s.wash, s.washFloorAlpha, cell, g, light))
                            ++disagree;
                    }
                    if (glowReadable(s.wash, s.washFloorAlpha, cell, 0, light) !=
                        palette::washReadable(s.wash, s.washFloorAlpha, light))
                        ++zeroDisagree;
                }
            }
        }
    }
    CHECK(checked > 10000, "the fixture: a wide sweep");
    CHECK_EQ(disagree, 0, "glowReadable is the rule written out again, over the floor wash, both schemes");
    CHECK_EQ(zeroDisagree, 0, "at glowAlpha 0 it is the wash rule at the floor");
    CHECK(glowReadable(Rgba{1, 0, 0}, 0, Rgba{0, 0, 1}, 0, true), "nothing over the references passes");
    CHECK(!glowReadable(Rgba{0, 0, 0}, 0.3, Rgba{0.1, 0.1, 0.1}, 0.9, true),
          "a near-black glow over the light references fails");
    CHECK(!glowReadable(Rgba{0.5, 0.5, 0.5}, 0.3, Rgba{1, 1, 1}, 0.9, false),
          "a white glow over the dark references fails");
}

void testGlowAlpha() {
    g_context = "glow alpha";
    // A flat cover: every cell the wash's colour, so floor and glow together make the top, which passes.
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const palette::SchemeSpec &spec = light ? palette::kLightSpec : palette::kDarkSpec;
        bool flatAtStart = true;
        for (int h = 0; h < 360; h += 15) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, h);
            Rgba cells[kGlowCells];
            for (Rgba &c : cells) c = s.wash;
            flatAtStart = flatAtStart && std::fabs(glowAlphaFor(s, cells, light) - startOf(s)) < 1e-12;
        }
        CHECK(flatAtStart, light ? "light: a flat cover's glow starts and stays where floor and glow make the top"
                                 : "dark: a flat cover's glow starts and stays where floor and glow make the top");
    }
    palette::Scheme none;
    Rgba greys[kGlowCells];
    CHECK_DOUBLE_EQ(glowAlphaFor(none, greys, false), 0.0, "no wash, no glow");

    // Every pair of wash hue and cell hue, every 15 degrees, one odd cell among the wash's: the highest step that passes.
    int pairs = 0, binding = 0, notHighest = 0, failing = 0;
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const palette::SchemeSpec &spec = light ? palette::kLightSpec : palette::kDarkSpec;
        for (int wh = 0; wh < 360; wh += 15) {
            const palette::Scheme s = schemeAt(spec, spec.washCap, wh);
            const double start = startOf(s);
            for (int ch = 0; ch < 360; ch += 15) {
                Rgba cells[kGlowCells];
                for (Rgba &c : cells) c = s.wash;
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
    const palette::Scheme teal = schemeAt(palette::kDarkSpec, palette::kDarkSpec.washCap, 195);
    Rgba cells[kGlowCells];
    for (Rgba &c : cells) c = teal.wash;
    cells[0] = palette::fromOKLCh(palette::kDarkSpec.washL, palette::kDarkSpec.washCap, 150);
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

void testWashFromPixels() {
    g_context = "wash from pixels";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, grey{128, 128, 128, 255};
    const std::vector<uint8_t> cover = quadrants(32, red, green, blue, grey);
    const std::optional<ArtWash> wash = washFromPixels(cover.data(), 32, 32, 32 * 4, false);
    CHECK(wash.has_value(), "a coloured cover has one");
    if (!wash) return;
    const palette::Palette p = palette::paletteFromPixels(cover.data(), 32, 32, 32 * 4, false);
    CHECK(sameRGB(rgbOf(wash->dark), p.dark.wash) && sameRGB(rgbOf(wash->light), p.light.wash), "the palette's colours");
    CHECK_DOUBLE_EQ(wash->dark.topAlpha, p.dark.washTopAlpha * 0.72, "less of its top");
    CHECK_DOUBLE_EQ(wash->light.floorAlpha, p.light.washFloorAlpha * 0.55, "and of its floor");
    CHECK(sameRGB(rgbOf(wash->dark.glow[15]), p.dark.wash), "a grey cell takes the wash's colour");
    CHECK(!sameRGB(rgbOf(wash->dark.glow[0]), rgbOf(wash->dark.glow[3])), "the others have their own");
    CHECK(&wash->forAppearance(true) == &wash->dark && &wash->forAppearance(false) == &wash->light, "one for each appearance");

    const auto pixels = glowPixels(wash->dark);
    bool same = true;
    for (size_t i = 0; i < (size_t)kGlowCells; i++) {
        const GlowCell &c = wash->dark.glow[i];
        same = same && pixels[i * 4] == std::lround(c.r * 255) && pixels[i * 4 + 1] == std::lround(c.g * 255) &&
               pixels[i * 4 + 2] == std::lround(c.b * 255) && pixels[i * 4 + 3] == 255;
    }
    CHECK(same, "the glow's pixels are the cells, opaque");
    WashColor odd;
    odd.glow[0] = {-0.5, 2, 0.5};
    CHECK(glowPixels(odd)[0] == 0 && glowPixels(odd)[1] == 255 && glowPixels(odd)[2] == 128, "within a byte");

    const std::vector<uint8_t> clear((size_t)32 * 32 * 4, 0);
    CHECK(!washFromPixels(clear.data(), 32, 32, 32 * 4, true), "a clear cover has none");
    CHECK(!washFromPixels(nullptr, 0, 0, 0, true), "nor has no cover");
}

void testWanted() {
    g_context = "whether decodes work it out";
    CHECK(!washWanted(), "not to begin with");
    CHECK(followWashWanted(true) && washWanted(), "turned on, once");
    CHECK(!followWashWanted(true) && washWanted(), "on again asks for nothing");
    CHECK(!followWashWanted(false) && !washWanted(), "nor does off");
    setWashWanted(true);
    CHECK(washWanted() && !followWashWanted(true), "on at launch clears nothing");
    setWashWanted(false);
}

}  // namespace

int main() {
    testCells();
    testGlowRule();
    testGlowAlpha();
    testWashFromPixels();
    testWanted();
    TEST_MAIN_END();
}
