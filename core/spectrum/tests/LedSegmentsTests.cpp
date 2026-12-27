#include "spectrum/LedSegments.h"
#include "common/tests/Check.h"

using namespace jl::spectrum;

TEST(segmentsAreWholePixels) {
    const LedGrid two = ledGrid(160, 2);
    CHECK_EQ(two.pitch, 4.0);
    CHECK_EQ(two.lit, 3.0);
    CHECK_EQ(two.count, 40);
    const LedGrid odd = ledGrid(161, 1.5);                         // 4 points would be 6 pixels, 1 point 1.5
    CHECK_NEAR(odd.pitch * 1.5, 6.0, 1e-9);
    CHECK_NEAR(odd.lit * 1.5, 4.0, 1e-9);
    CHECK_EQ(odd.count, 41);                                       // the last one is cut off
    CHECK(ledGrid(8, 1));
    CHECK(!ledGrid(7.9, 1));
    CHECK(!ledGrid(0, 2));
}

TEST(levelsLightWholeSegments) {
    const LedGrid g = ledGrid(160, 2);
    CHECK_EQ(g.segments(0), 0);
    CHECK_EQ(g.levelOf(0), 0.0);
    CHECK_EQ(g.segments(0.001), 1 - 1);                            // a hair
    CHECK_EQ(g.segments(0.01), 1);
    CHECK_EQ(g.segments(0.5), 20);
    CHECK_EQ(g.levelOf(0.5), 0.5);
    CHECK_EQ(g.segments(0.501), 20);
    CHECK_EQ(g.segments(0.51), 21);
    CHECK_EQ(g.levelOf(0.51), 0.525);
    CHECK_EQ(g.segments(1), 40);
    CHECK_EQ(g.segments(7), 40);
    CHECK_EQ(g.segments(-1), 0);
    CHECK_EQ(ledGrid(161, 1).levelOf(1), 1.0);
}

namespace {
std::string text(const std::vector<LedGlow::Run>& runs) {
    std::string out;
    for (const auto& r : runs) out += std::to_string(r.bar) + ":" + std::to_string(r.from) + "-" + std::to_string(r.to) + "@" + std::to_string(r.step) + " ";
    return out;
}
}

TEST(theGlowFadesOut) {
    LedGlow glow;
    CHECK_EQ(text(glow.glow({4, 0}, 10, 100.0, 0.5)), "");         // nothing was lit before
    CHECK_EQ(text(glow.glow({1, 0}, 10, 100.0, 0.5)), "0:1-4@7 ");
    CHECK_EQ(text(glow.glow({1, 2}, 10, 100.25, 0.5)), "0:1-4@4 ");
    CHECK_EQ(text(glow.glow({1, 0}, 10, 100.25, 0.5)), "0:1-4@4 1:0-2@7 ");
    CHECK_EQ(text(glow.glow({3, 0}, 10, 100.3, 0.5)), "0:3-4@3 1:0-2@7 ");
    CHECK_EQ(text(glow.glow({0, 0}, 10, 100.45, 0.5)), "0:0-3@5 0:3-4@0 1:0-2@4 ");
    CHECK_EQ(text(glow.glow({0, 0}, 10, 101.0, 0.5)), "");
}

TEST(anotherGridOrSilenceEndsTheGlow) {
    LedGlow glow;
    const auto left = [&] { glow.glow({4, 4}, 10, 1.0, 0.5); };
    left();
    CHECK_EQ(text(glow.glow({0, 0}, 11, 1.1, 0.5)), "");
    left();
    CHECK_EQ(text(glow.glow({0, 0, 0}, 10, 1.1, 0.5)), "");
    left();
    CHECK_EQ(text(glow.glow({0, 0, 0, 0}, 5, 1.1, 0.5)), "");      // as many segments in all
    left();
    glow.clear();
    CHECK_EQ(text(glow.glow({0, 0}, 10, 1.1, 0.5)), "");
}
