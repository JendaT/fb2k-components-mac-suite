#include "common/tests/Check.h"
#include "vectorscope/ScopeEngine.h"

using namespace jl;
using namespace jl::vectorscope;

namespace {
constexpr double kRate = 48000, kDt = 1.0 / 64;
using Changed = ScopeEngine::Changed;

// 750 frames of a slow triangle, the right channel times `right`
std::vector<float> sound(float right) {
    std::vector<float> lr;
    for (int i = 0; i < 750; ++i) {
        const float v = static_cast<float>(i % 100 < 50 ? i % 50 - 25 : 25 - i % 50) / 50.0f;
        lr.insert(lr.end(), {v, v * right});
    }
    return lr;
}

ScopeEngine sized(const ScopeSettings& settings, double side = 200) {
    ScopeEngine e;
    e.applySettings(settings);
    e.resize({side, side}, 1);
    return e;
}
std::vector<std::uint8_t> rendered(ScopeEngine& e, bool hostDark, const ScopeEngine::ColourMatch& match = {}) {
    std::vector<std::uint8_t> out(static_cast<std::size_t>(e.side() * e.side()) * 4);
    e.render(out.data(), hostDark, match);
    return out;
}
// Of the brightest pixel
std::array<int, 4> strongest(const std::vector<std::uint8_t>& rgba) {
    std::array<int, 4> best{};
    for (std::size_t i = 0; i < rgba.size(); i += 4)
        if (rgba[i + 3] > best[3]) best = {rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]};
    return best;
}
}

TEST(nothingBeforeItHasASize) {
    ScopeEngine e;
    CHECK(e.step(sound(1), kRate, kDt) == Changed{});
    CHECK(!e.lit());
    CHECK_EQ(e.side(), 0);
    CHECK(e.layout().plot.empty());
}

TEST(resolutionGoesInSteps) {
    ScopeSettings s;
    s.showCorrelation = false;
    s.showLabels = false;
    ScopeEngine e = sized(s, 132);                                 // a plot of 120
    CHECK_EQ(e.side(), 128);
    e.step(sound(1), kRate, kDt);
    CHECK(e.lit());
    e.resize({140, 140}, 1);                                       // 128: the glow stays
    CHECK_EQ(e.side(), 128);
    CHECK(e.lit());
    e.resize({140, 140}, 2);
    CHECK_EQ(e.side(), 256);
    CHECK(!e.lit());
    e.resize({60, 60}, 1);                                         // a plot of 48, and a step is 16
    CHECK_EQ(e.side(), 48);
    e.resize({28, 28}, 1);                                         // a plot of 16
    CHECK_EQ(e.side(), 32);
    e.resize({3000, 3000}, 2);
    CHECK_EQ(e.side(), 1024);
    e.step(sound(1), kRate, kDt);
    e.resize({20, 20}, 1);                                         // no room for a plot: what there was waits
    CHECK(e.layout().plot.empty());
    CHECK_EQ(e.side(), 1024);
    CHECK(!e.step(sound(1), kRate, kDt).trace);
}

TEST(traceFadesAndThenRests) {
    ScopeEngine e = sized({});
    CHECK(!e.step({}, 0, kDt).trace);                              // nothing to fade
    CHECK(e.step(sound(1), kRate, kDt).trace);
    int steps = 0;
    while (e.lit() && steps < 1000) { CHECK(e.step({}, 0, kDt).trace); ++steps; }
    CHECK(steps > 20 && steps < 1000);
    CHECK(!e.step({}, 0, kDt).trace);
}

TEST(soundWithoutARateIsNone) {
    ScopeEngine e = sized({});
    CHECK(!e.step(sound(1), 0, kDt).trace);
    CHECK(!e.lit());
}

TEST(anotherKindOfTraceStartsEmpty) {
    ScopeSettings s;
    ScopeEngine e = sized(s);
    e.step(sound(1), kRate, kDt);
    s.gridOpacity = 80;
    e.applySettings(s);
    CHECK(e.lit());
    s.bandTrace = !s.bandTrace;
    e.applySettings(s);
    CHECK(!e.lit());
    CHECK(e.side() > 0);
}

TEST(barsEaseToTheReading) {
    ScopeSettings s;
    s.bandMeters = false;
    ScopeEngine e = sized(s);
    CHECK(e.bar(0).silent);
    CHECK(e.step(sound(1), kRate, kDt).meter);
    CHECK_NEAR(e.bar(0).value, 1 - std::exp(-kDt / 0.08), 1e-6);
    CHECK(!e.bar(0).silent);
    CHECK(e.bar(1).silent && e.bar(2).silent);                     // only one is used
    for (int i = 0; i < 300; ++i) e.step(sound(1), kRate, kDt);
    CHECK_EQ(e.bar(0).value, 1.0f);
    CHECK(!e.step(sound(1), kRate, kDt).meter);                    // at rest there is nothing to draw
    e.step(sound(-1), kRate, kDt);
    for (int i = 0; i < 6; ++i) e.step(sound(-1), kRate, kDt);
    CHECK_EQ(e.bar(0).high, 1.0f);                                 // held
    CHECK_EQ(e.bar(0).low, e.bar(0).value);
}

TEST(aSilentBarGoesBackFirst) {
    ScopeEngine e = sized({});
    for (int i = 0; i < 100; ++i) e.step(sound(1), kRate, kDt);
    int left = 0;
    while (!e.bar(1).silent && left < 2000) { e.step({}, 0, kDt); ++left; }
    CHECK(left > 20 && left < 2000);
    CHECK_EQ(e.bar(1).value, 0.0f);
    CHECK_EQ(e.bar(1).high, 0.0f);
}

TEST(clearing) {
    ScopeSettings s;
    ScopeEngine e = sized(s);
    e.step(sound(1), kRate, kDt);
    CHECK((e.clear() == Changed{true, true}));
    CHECK(!e.lit());
    CHECK(e.bar(0).silent && e.bar(0).value == 0 && e.bar(0).high == 0);
    s.showCorrelation = false;
    e.applySettings(s);
    CHECK((e.clear() == Changed{false, true}));                    // no meter to draw
}

TEST(barsMoveWithoutAMeterButNobodyDraws) {
    ScopeSettings s;
    s.showCorrelation = s.bandMeters = false;
    ScopeEngine e = sized(s);
    CHECK(!e.step(sound(1), kRate, kDt).meter);
    CHECK(e.bar(0).value > 0);
}

TEST(coloursOfTheAppearanceAreMatchedOnce) {
    ScopeSettings s;
    s.bandTrace = false;
    s.light.trace = 0xFF0000FF;
    s.dark.trace = 0xFF00FF00;
    ScopeEngine e = sized(s);
    for (int i = 0; i < 20; ++i) e.step(sound(1), kRate, kDt);
    std::vector<std::size_t> matched;
    const auto swapRedAndBlue = [&](std::span<std::uint32_t> px) {
        matched.push_back(px.size());
        for (std::uint32_t& p : px) p = (p & 0xFF00FF00u) | (p & 0xFF) << 16 | (p >> 16 & 0xFF);
    };
    const auto light = strongest(rendered(e, false, swapRedAndBlue));
    CHECK(light[0] > 200 && light[1] == 0 && light[2] == 0);       // blue, matched to red
    CHECK((matched == std::vector<std::size_t>{256, 3}));
    rendered(e, true, swapRedAndBlue);
    CHECK_EQ(matched.size(), 2u);                                  // kept until told
    e.recolour();
    CHECK(strongest(rendered(e, true))[1] > 200);
}

TEST(bandColoursAreMatchedToo) {
    ScopeSettings s;
    s.colours = ColorModeLight;
    s.light.bands = {0xFFFF0000, 0xFFFF0000, 0xFFFF0000};
    ScopeEngine e = sized(s);
    for (int i = 0; i < 20; ++i) e.step(sound(1), kRate, kDt);
    const auto plain = strongest(rendered(e, true));               // the setting decides, not the host
    CHECK(plain[0] > 100 && plain[1] == 0 && plain[2] == 0);
    e.recolour();
    const auto matched = strongest(rendered(e, true, [](std::span<std::uint32_t> px) { for (auto& p : px) p = (p & 0xFF00FF00u) | (p & 0xFF) << 16; }));
    CHECK(matched[0] == 0 && matched[2] > 100);
}
