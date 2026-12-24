//
//  ShellLookTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for core/shell/ShellLook: the effective look (Reduce
//  Transparency gives Solid, Glass before macOS 26 has no Liquid Glass),
//  the look variants (Large corners, Clear glass; P12-6), the band surfaces
//  and styles in window and tabs mode, and the Preferences notes.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "shell/ShellLook.h"

#include <cstdio>
#include <string>

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
        }                                                                        \
    } while (0)

using namespace jl::shell;

// Today's look: Standard corners and Frosted glass, without Increase Contrast.
static EffectiveLook standardLook(Look stored, bool reduceTransparency, bool hasLiquidGlass) {
    return effectiveLook(stored, Corners::Standard, GlassStyle::Frosted, reduceTransparency, false, hasLiquidGlass);
}

static void testEffectiveLook() {
    // Glass on macOS 26 and later: Liquid Glass on the bands.
    CHECK((standardLook(Look::Glass, false, true) == EffectiveLook{Look::Glass, true}));
    // Glass before macOS 26: still Glass, without Liquid Glass.
    CHECK((standardLook(Look::Glass, false, false) == EffectiveLook{Look::Glass, false}));
    // Reduce Transparency gives Solid, with or without Liquid Glass.
    CHECK((standardLook(Look::Glass, true, true) == EffectiveLook{Look::Solid, false}));
    CHECK((standardLook(Look::Glass, true, false) == EffectiveLook{Look::Solid, false}));
    // Solid stays Solid and never uses Liquid Glass.
    CHECK((standardLook(Look::Solid, false, true) == EffectiveLook{Look::Solid, false}));
    CHECK((standardLook(Look::Solid, false, false) == EffectiveLook{Look::Solid, false}));
    CHECK((standardLook(Look::Solid, true, true) == EffectiveLook{Look::Solid, false}));
}

static void testBandSurface() {
    CHECK(bandSurface(standardLook(Look::Glass, false, true)) == BandSurface::LiquidGlass);
    CHECK(bandSurface(standardLook(Look::Glass, false, false)) == BandSurface::GlassFill);
    CHECK(bandSurface(standardLook(Look::Glass, true, true)) == BandSurface::SolidFill);
    CHECK(bandSurface(standardLook(Look::Solid, false, true)) == BandSurface::SolidFill);
    CHECK(bandSurface(standardLook(Look::Solid, false, false)) == BandSurface::SolidFill);
    // Window mode never uses 0.2.0's vibrancy surface.
    for (Look stored : {Look::Glass, Look::Solid}) {
        for (bool rt : {false, true}) {
            for (bool lg : {false, true}) {
                CHECK(bandSurface(standardLook(stored, rt, lg)) != BandSurface::Vibrancy);
            }
        }
    }
}

static void testRadius() {
    // Large corners in every look, on every system; Standard is today's 12.
    for (Look stored : {Look::Glass, Look::Solid}) {
        for (GlassStyle glass : {GlassStyle::Frosted, GlassStyle::Clear}) {
            for (bool rt : {false, true}) {
                for (bool ic : {false, true}) {
                    for (bool lg : {false, true}) {
                        CHECK(effectiveLook(stored, Corners::Standard, glass, rt, ic, lg).radius == kRadius);
                        CHECK(effectiveLook(stored, Corners::Large, glass, rt, ic, lg).radius == kRadiusLarge);
                    }
                }
            }
        }
    }
    CHECK(kRadius == 12 && kRadiusLarge == 18);
}

static void testClear() {
    // Clear glass is drawn for Glass, with or without Liquid Glass.
    for (bool lg : {false, true}) {
        const EffectiveLook clear = effectiveLook(Look::Glass, Corners::Standard, GlassStyle::Clear, false, false, lg);
        CHECK(clear.clear);
        CHECK(clear.look == Look::Glass && clear.liquidGlass == lg);
        CHECK(!effectiveLook(Look::Glass, Corners::Standard, GlassStyle::Frosted, false, false, lg).clear);
        // Increase Contrast keeps Frosted; the look stays Glass.
        const EffectiveLook contrast = effectiveLook(Look::Glass, Corners::Large, GlassStyle::Clear, false, true, lg);
        CHECK(!contrast.clear && contrast.look == Look::Glass && contrast.radius == kRadiusLarge);
        // Reduce Transparency draws Solid, which has no glass style.
        const EffectiveLook reduced = effectiveLook(Look::Glass, Corners::Standard, GlassStyle::Clear, true, false, lg);
        CHECK(!reduced.clear && reduced.look == Look::Solid && !reduced.liquidGlass);
        // Solid never draws Clear.
        CHECK(!effectiveLook(Look::Solid, Corners::Standard, GlassStyle::Clear, false, false, lg).clear);
        CHECK(!effectiveLook(Look::Solid, Corners::Large, GlassStyle::Clear, false, true, lg).clear);
    }
    // The look variants never change what is drawn otherwise.
    for (Look stored : {Look::Glass, Look::Solid}) {
        for (bool rt : {false, true}) {
            for (bool lg : {false, true}) {
                const EffectiveLook base = standardLook(stored, rt, lg);
                const EffectiveLook varied = effectiveLook(stored, Corners::Large, GlassStyle::Clear, rt, false, lg);
                CHECK(varied.look == base.look && varied.liquidGlass == base.liquidGlass);
            }
        }
    }
    // Existing installs: the defaults are today's look.
    CHECK((standardLook(Look::Glass, false, true) == EffectiveLook{Look::Glass, true, kRadius, false}));
}

static void testBandStyle() {
    const EffectiveLook liquid = effectiveLook(Look::Glass, Corners::Large, GlassStyle::Clear, false, false, true);
    CHECK((bandStyle(liquid) == BandStyle{BandSurface::LiquidGlass, kRadiusLarge, true}));
    const EffectiveLook fill = effectiveLook(Look::Glass, Corners::Standard, GlassStyle::Clear, false, false, false);
    CHECK((bandStyle(fill) == BandStyle{BandSurface::GlassFill, kRadius, true}));
    const EffectiveLook frosted = standardLook(Look::Glass, false, true);
    CHECK((bandStyle(frosted) == BandStyle{BandSurface::LiquidGlass, kRadius, false}));
    const EffectiveLook solid = effectiveLook(Look::Solid, Corners::Large, GlassStyle::Clear, false, false, true);
    CHECK((bandStyle(solid) == BandStyle{BandSurface::SolidFill, kRadiusLarge, false}));
    // The surface is always bandSurface's.
    for (Look stored : {Look::Glass, Look::Solid}) {
        for (Corners corners : {Corners::Standard, Corners::Large}) {
            for (GlassStyle glass : {GlassStyle::Frosted, GlassStyle::Clear}) {
                for (bool ic : {false, true}) {
                    for (bool lg : {false, true}) {
                        const EffectiveLook look = effectiveLook(stored, corners, glass, false, ic, lg);
                        CHECK(bandStyle(look).surface == bandSurface(look));
                        CHECK(bandStyle(look).radius == look.radius && bandStyle(look).clear == look.clear);
                    }
                }
            }
        }
    }
    // A radius or a glass change alone is another style (the band rebuilds its surface).
    CHECK(!(bandStyle(frosted) == bandStyle(effectiveLook(Look::Glass, Corners::Large, GlassStyle::Frosted, false, false, true))));
    CHECK(!(bandStyle(frosted) == bandStyle(effectiveLook(Look::Glass, Corners::Standard, GlassStyle::Clear, false, false, true))));
}

static void testTabsBandStyle() {
    // Tabs mode: 0.2.0's surface at 12, never Clear.
    CHECK((tabsBandStyle(true) == BandStyle{BandSurface::LiquidGlass, kRadius, false}));
    CHECK((tabsBandStyle(false) == BandStyle{BandSurface::Vibrancy, kRadius, false}));
}

static void testTabsBandSurface() {
    // 0.2.0's surface: Liquid Glass on macOS 26 and later, vibrancy before.
    CHECK(tabsBandSurface(true) == BandSurface::LiquidGlass);
    CHECK(tabsBandSurface(false) == BandSurface::Vibrancy);
}

static void testSurfaceNames() {
    CHECK(std::string(surfaceName(BandSurface::LiquidGlass)) == "liquid glass");
    CHECK(std::string(surfaceName(BandSurface::Vibrancy)) == "vibrancy");
    CHECK(std::string(surfaceName(BandSurface::GlassFill)) == "glass fill");
    CHECK(std::string(surfaceName(BandSurface::SolidFill)) == "solid fill");
}

static void testLookNote() {
    CHECK(lookNote(false, true) == LookNote::None);
    CHECK(lookNote(false, false) == LookNote::NoLiquidGlass);
    CHECK(lookNote(true, true) == LookNote::ReduceTransparency);
    // Both: Glass isn't drawn at all, so the Reduce Transparency note wins.
    CHECK(lookNote(true, false) == LookNote::ReduceTransparency);
}

static void testGlassNote() {
    // Only when Glass is chosen and drawn, and Increase Contrast keeps it Frosted.
    CHECK(glassNote(Look::Glass, false, true) == LookNote::IncreaseContrast);
    CHECK(glassNote(Look::Glass, false, false) == LookNote::None);
    CHECK(glassNote(Look::Glass, true, true) == LookNote::None);   // Solid is drawn
    CHECK(glassNote(Look::Solid, false, true) == LookNote::None);
    CHECK(glassNote(Look::Solid, false, false) == LookNote::None);
}

int main() {
    testEffectiveLook();
    testBandSurface();
    testRadius();
    testClear();
    testBandStyle();
    testTabsBandStyle();
    testTabsBandSurface();
    testSurfaceNames();
    testLookNote();
    testGlassNote();
    std::printf("ShellLook: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
