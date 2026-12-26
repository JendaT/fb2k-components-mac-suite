#include "common/tests/Check.h"
#include "vectorscope/ScopeSettings.h"
#include <functional>
#include <initializer_list>

using namespace jl;
using namespace jl::vectorscope;

namespace {
constexpr std::int64_t kHuge = (std::int64_t{1} << 32) + 5;

ScopeSettings with(const std::string& key, std::int64_t value) {
    const auto store = makeMemorySettings();
    store->setInt(key, value);
    const ScopeSettings s = loadSettings(*store);
    CHECK_EQ(store->getInt(key, value + 1), value);                // reading never corrects what is stored
    CHECK_EQ(store->keys("foo_jl_vectorscope.").size(), 1);
    return s;
}

// The default settings with one thing changed.
void changes(const std::string& key, std::initializer_list<std::int64_t> values, const std::function<void(ScopeSettings&, std::int64_t)>& change) {
    for (const std::int64_t v : values) {
        ScopeSettings expected;
        change(expected, v);
        CHECK(with(key, v) == expected);
    }
}
}

TEST(emptyStoreGivesTheDefaults) {
    const auto store = makeMemorySettings();
    CHECK(loadSettings(*store) == ScopeSettings());
    CHECK(store->keys("foo_jl_vectorscope.").empty());
    const ScopeSettings s;
    CHECK(!s.lissajous && s.connect && s.bandTrace && s.bandMeters && s.showCorrelation && s.autoGain && s.showGrid && s.showLabels && !s.glass);
    CHECK_EQ(s.meterPosition, 4);
    CHECK_EQ(s.persistence, 0.101);
    CHECK_EQ(s.rangeHold, 0.2);
    CHECK_NEAR(s.brightness, 1.53294, 1e-5);
}

// Each compares with one number, so an unknown one picks the other choice.
TEST(choices) {
    changes("foo_jl_vectorscope.scope_style", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.lissajous = v == 1; });
    changes("foo_jl_vectorscope.draw_mode", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.connect = v != 1; });
    changes("foo_jl_vectorscope.trace_color_mode", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.bandTrace = v == 1; });
    changes("foo_jl_vectorscope.correlation_mode", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.bandMeters = v == 1; });
}

TEST(switches) {
    changes("foo_jl_vectorscope.auto_gain", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.autoGain = v != 0; });
    changes("foo_jl_vectorscope.show_correlation", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.showCorrelation = v != 0; });
    changes("foo_jl_vectorscope.show_grid", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.showGrid = v != 0; });
    changes("foo_jl_vectorscope.show_labels", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.showLabels = v != 0; });
    changes("foo_jl_vectorscope.glass_background", {-1, 0, 1, 2, kHuge}, [](auto& s, auto v) { s.glass = v != 0; });
}

TEST(rangesAreKept) {
    const auto range = [](std::int64_t v, std::int64_t low, std::int64_t high) { return static_cast<int>(v < low ? low : v > high ? high : v); };
    changes("foo_jl_vectorscope.persistence_ms", {-1, 19, 20, 500, 2000, 2001, kHuge}, [&](auto& s, auto v) { s.persistence = range(v, 20, 2000) / 1000.0; });
    changes("foo_jl_vectorscope.gain_db", {-1, 0, 12, 36, 37, kHuge}, [&](auto& s, auto v) { s.gainDb = range(v, 0, 36); });
    changes("foo_jl_vectorscope.correlation_bar_thickness", {-1, 3, 4, 10, 24, 25, kHuge}, [&](auto& s, auto v) { s.barThickness = range(v, 4, 24); });
    changes("foo_jl_vectorscope.integration_ms", {-1, 99, 100, 500, 3000, 3001, kHuge}, [&](auto& s, auto v) { s.integration = range(v, 100, 3000) / 1000.0; });
    changes("foo_jl_vectorscope.correlation_range_hold_ms", {-1, 0, 1, 1000, 5000, 5001, kHuge}, [&](auto& s, auto v) { s.rangeHold = range(v, 0, 5000) / 1000.0; });
    changes("foo_jl_vectorscope.xover_low_hz", {-1, 39, 40, 300, 1000, 1001, kHuge}, [&](auto& s, auto v) { s.lowHz = range(v, 40, 1000); });
    changes("foo_jl_vectorscope.xover_high_hz", {-1, 999, 1000, 4000, 12000, 12001, kHuge}, [&](auto& s, auto v) { s.highHz = range(v, 1000, 12000); });
    changes("foo_jl_vectorscope.grid_opacity", {-1, 0, 50, 100, 101, kHuge}, [&](auto& s, auto v) { s.gridOpacity = range(v, 0, 100); });
}

TEST(brightnessGrowsEvenly) {
    CHECK_NEAR(with("foo_jl_vectorscope.brightness", -1).brightness, 0.1, 1e-6);
    CHECK_NEAR(with("foo_jl_vectorscope.brightness", 0).brightness, 0.1, 1e-6);
    CHECK_NEAR(with("foo_jl_vectorscope.brightness", 50).brightness, 0.632456, 1e-6);
    CHECK_NEAR(with("foo_jl_vectorscope.brightness", 100).brightness, 4, 1e-6);
    CHECK_NEAR(with("foo_jl_vectorscope.brightness", kHuge).brightness, 4, 1e-6);
}

TEST(dotSizeBelowTheSmallestIsAuto) {
    changes("foo_jl_vectorscope.dot_size", {-1, 0, 1, 9}, [](auto& s, auto) { s.dotSize = 0; });
    changes("foo_jl_vectorscope.dot_size", {10, 25, 80}, [](auto& s, auto v) { s.dotSize = static_cast<double>(v) / 10; });
    changes("foo_jl_vectorscope.dot_size", {81, kHuge}, [](auto& s, auto) { s.dotSize = 8; });
}

// The layout decides what an unknown position means. A number above 32 bits is cut.
TEST(meterPositionIsNotChecked) {
    changes("foo_jl_vectorscope.correlation_position", {-1, 0, 1, 2, 3, 4, 5, 9}, [](auto& s, auto v) { s.meterPosition = static_cast<int>(v); });
    CHECK_EQ(with("foo_jl_vectorscope.correlation_position", kHuge).meterPosition, 5);
}

// A known fault: above 2 the colours are the dark ones, the appearance stays the system's.
TEST(colourModeIsReadInTwoWays) {
    changes("foo_jl_vectorscope.color_mode", {-1, 0}, [](auto& s, auto) { s.colours = s.appearance = ColorModeSystem; });
    changes("foo_jl_vectorscope.color_mode", {1, 2}, [](auto& s, auto v) { s.colours = s.appearance = static_cast<ColorMode>(v); });
    changes("foo_jl_vectorscope.color_mode", {3, kHuge}, [](auto& s, auto) { s.colours = ColorModeDark; });
}

TEST(thePanelsAppearance) {
    for (const bool hostDark : {false, true}) {
        CHECK_EQ(with(kKeyColorMode, 0).appearsDark(hostDark), hostDark);
        CHECK(!with(kKeyColorMode, 1).appearsDark(hostDark));
        CHECK(with(kKeyColorMode, 2).appearsDark(hostDark));
        CHECK_EQ(with(kKeyColorMode, 3).appearsDark(hostDark), hostDark);   // while the dark pair is drawn
        CHECK(with(kKeyColorMode, 3).usesDark(hostDark));
    }
}

TEST(coloursAreCutTo32Bits) {
    const std::initializer_list<std::int64_t> values{-1, 0, 0x80112233, kHuge};
    for (const bool dark : {false, true}) {
        const std::string end = dark ? "_dark" : "_light";
        const auto set = [dark](ScopeSettings& s) -> ColourSet& { return dark ? s.dark : s.light; };
        changes("foo_jl_vectorscope.trace_color" + end, values, [&](auto& s, auto v) { set(s).trace = static_cast<std::uint32_t>(v); });
        changes("foo_jl_vectorscope.bg_color" + end, values, [&](auto& s, auto v) { set(s).background = static_cast<std::uint32_t>(v); });
        changes("foo_jl_vectorscope.grid_color" + end, values, [&](auto& s, auto v) { set(s).grid = static_cast<std::uint32_t>(v); });
        std::size_t b = 0;
        for (const char* band : {"low", "mid", "high"}) {
            changes("foo_jl_vectorscope.band_" + std::string(band) + "_color" + end, values, [&](auto& s, auto v) { set(s).bands[b] = static_cast<std::uint32_t>(v); });
            ++b;
        }
    }
}

TEST(analyzerFollowsTheSettings) {
    const auto a = analyzerSettings(ScopeSettings());
    CHECK_EQ(a.integrationSeconds, 0.284);
    CHECK_EQ(a.lowHz, 160);
    CHECK_EQ(a.highHz, 2000);
    CHECK_EQ(a.manualGain, 1);
    CHECK(a.multiband && a.bandTrace && !a.lissajous && a.autoGain);
    CHECK_NEAR(analyzerSettings(with(kKeyGainDb, 12)).manualGain, 3.98107, 1e-5);
    CHECK_NEAR(analyzerSettings(with(kKeyGainDb, 36)).manualGain, 63.0957, 1e-4);
    // The bands are metered only while their bars are shown.
    CHECK(!analyzerSettings(with(kKeyShowCorrelation, 0)).multiband);
    CHECK(!analyzerSettings(with(kKeyCorrelationMode, 0)).multiband);
}
