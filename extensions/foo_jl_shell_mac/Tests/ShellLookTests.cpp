//
//  ShellLookTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for Core/ShellLook: the effective look (Reduce
//  Transparency gives Solid, Glass before macOS 26 has no Liquid Glass),
//  the band surfaces in window and tabs mode, and the Preferences note.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellLook.h"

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

using namespace jlshell;

static void testEffectiveLook() {
    // Glass on macOS 26 and later: Liquid Glass on the bands.
    CHECK((effectiveLook(Look::Glass, false, true) == EffectiveLook{Look::Glass, true}));
    // Glass before macOS 26: still Glass, without Liquid Glass.
    CHECK((effectiveLook(Look::Glass, false, false) == EffectiveLook{Look::Glass, false}));
    // Reduce Transparency gives Solid, with or without Liquid Glass.
    CHECK((effectiveLook(Look::Glass, true, true) == EffectiveLook{Look::Solid, false}));
    CHECK((effectiveLook(Look::Glass, true, false) == EffectiveLook{Look::Solid, false}));
    // Solid stays Solid and never uses Liquid Glass.
    CHECK((effectiveLook(Look::Solid, false, true) == EffectiveLook{Look::Solid, false}));
    CHECK((effectiveLook(Look::Solid, false, false) == EffectiveLook{Look::Solid, false}));
    CHECK((effectiveLook(Look::Solid, true, true) == EffectiveLook{Look::Solid, false}));
}

static void testBandSurface() {
    CHECK(bandSurface(effectiveLook(Look::Glass, false, true)) == BandSurface::LiquidGlass);
    CHECK(bandSurface(effectiveLook(Look::Glass, false, false)) == BandSurface::GlassFill);
    CHECK(bandSurface(effectiveLook(Look::Glass, true, true)) == BandSurface::SolidFill);
    CHECK(bandSurface(effectiveLook(Look::Solid, false, true)) == BandSurface::SolidFill);
    CHECK(bandSurface(effectiveLook(Look::Solid, false, false)) == BandSurface::SolidFill);
    // Window mode never uses 0.2.0's vibrancy surface.
    for (Look stored : {Look::Glass, Look::Solid}) {
        for (bool rt : {false, true}) {
            for (bool lg : {false, true}) {
                CHECK(bandSurface(effectiveLook(stored, rt, lg)) != BandSurface::Vibrancy);
            }
        }
    }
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

int main() {
    testEffectiveLook();
    testBandSurface();
    testTabsBandSurface();
    testSurfaceNames();
    testLookNote();
    std::printf("ShellLook: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
