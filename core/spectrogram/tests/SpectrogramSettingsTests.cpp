//
//  SpectrogramSettingsTests.cpp
//
//  What the picture and its frame read from the stored settings: the defaults
//  of an empty store, each key, and values that no control offers.
//

#include "common/tests/Check.h"
#include "spectrogram/SpectrogramSettings.h"
#include <memory>

using namespace jl::spectrogram;
using namespace jl::spectrogram::config;

namespace {
struct Setting { const char* key; std::int64_t value; };

std::unique_ptr<jl::SettingsStore> storeWith(std::vector<Setting> settings) {
    auto store = jl::makeMemorySettings();
    for (const Setting& s : settings) store->setInt(std::string("foo_jl_spectrogram.") + s.key, s.value);
    return store;
}
}

TEST(defaults) {
    const auto store = storeWith({});
    const Analysis a = readAnalysis(*store);
    CHECK_EQ(a.engine.fftSize, 4096);
    CHECK_EQ(a.engine.mode, SpectrogramEngine::ModeReassigned);
    CHECK_EQ(a.engine.window, SpectrogramEngine::WindowHann);
    CHECK_EQ(a.engine.scale, SpectrogramEngine::ScaleLog);
    CHECK_EQ(a.engine.minHz, 20.0);
    CHECK_EQ(a.engine.maxHz, 20000.0);
    CHECK_EQ(a.engine.topDb, 0.0f);
    CHECK_EQ(a.engine.rangeDb, 60.0f);
    CHECK_EQ(a.engine.slopeDb, 0.0f);
    CHECK_EQ(a.channel, ChannelMid);
    CHECK_EQ(a.scrollSpeed, 120);

    const Display d = readDisplay(*store, false);
    CHECK(!d.horizontal && !d.reverse && d.showFreqAxis && d.showLegend);
    CHECK_EQ(d.scale, SpectrogramEngine::ScaleLog);
    CHECK_EQ(d.minHz, 20);
    CHECK_EQ(d.maxHz, 20000);
    CHECK_EQ(d.topDb, 0);
    CHECK_EQ(d.rangeDb, 60);
    CHECK_EQ(d.colormap, 0);
    CHECK_EQ(d.gridOpacity, 15);
    CHECK_EQ(d.freqFontSize, 11.0);
    CHECK_EQ(d.dbFontSize, 11.0);
    CHECK_EQ(d.bgColorLight, 0xFFF2F2F2u);
    CHECK_EQ(d.bgColorDark, 0xFF161616u);
    CHECK_EQ(d.gridColorLight, 0xFF808080u);
    CHECK_EQ(d.gridColorDark, 0xFF909090u);
    CHECK_EQ(d.colorMode, ColorModeSystem);
    CHECK(store->keys("foo_jl_spectrogram.").empty());   // reading stores nothing
}

TEST(eachKey) {
    const auto store = storeWith({{"fft_size", 8192}, {"analysis_mode", 1}, {"window", 1}, {"channel", 3}, {"freq_scale", 2},
        {"min_hz", 55}, {"max_hz", 12345}, {"top_db", -11}, {"range_db", 95}, {"slope_tenths", 45}, {"colormap", 12},
        {"scroll_speed", 60}, {"orientation", 0}, {"reverse_scroll", 1}, {"show_freq_axis", 0}, {"show_legend", 0},
        {"grid_opacity", 73}, {"freq_font_size", 9}, {"db_font_size", 14}, {"bg_color_light", 0x80FEDCBA},
        {"bg_color_dark", 1}, {"grid_color_light", 2}, {"grid_color_dark", 3}, {"color_mode", 2}});
    const Analysis a = readAnalysis(*store);
    CHECK_EQ(a.engine.fftSize, 8192);
    CHECK_EQ(a.engine.mode, 1);
    CHECK_EQ(a.engine.window, 1);
    CHECK_EQ(a.engine.scale, 2);
    CHECK_EQ(a.engine.minHz, 55.0);
    CHECK_EQ(a.engine.maxHz, 12345.0);
    CHECK_EQ(a.engine.topDb, -11.0f);
    CHECK_EQ(a.engine.rangeDb, 95.0f);
    CHECK_EQ(a.engine.slopeDb, 4.5f);
    CHECK_EQ(a.channel, 3);
    CHECK_EQ(a.scrollSpeed, 60);
    const Display d = readDisplay(*store, false);
    CHECK(d.horizontal && d.reverse && !d.showFreqAxis && !d.showLegend);
    CHECK_EQ(d.scale, 2);
    CHECK_EQ(d.minHz, 55);
    CHECK_EQ(d.maxHz, 12345);
    CHECK_EQ(d.topDb, -11);
    CHECK_EQ(d.rangeDb, 95);
    CHECK_EQ(d.colormap, 12);
    CHECK_EQ(d.gridOpacity, 73);
    CHECK_EQ(d.freqFontSize, 9.0);
    CHECK_EQ(d.dbFontSize, 14.0);
    CHECK_EQ(d.bgColorLight, 0x80FEDCBAu);
    CHECK_EQ(d.bgColorDark, 1u);
    CHECK_EQ(d.gridColorLight, 2u);
    CHECK_EQ(d.gridColorDark, 3u);
    CHECK_EQ(d.colorMode, 2);
}

TEST(limits) {
    CHECK_EQ(readAnalysis(*storeWith({{"scroll_speed", 9}})).scrollSpeed, 10);
    CHECK_EQ(readAnalysis(*storeWith({{"scroll_speed", 481}})).scrollSpeed, 480);
    CHECK_EQ(readAnalysis(*storeWith({{"scroll_speed", std::int64_t{1} << 40}})).scrollSpeed, 480);
    // The engine gets the numbers as they are, the axis keeps them 100 Hz apart.
    const auto close = storeWith({{"min_hz", 200}, {"max_hz", 210}, {"range_db", 3}, {"freq_font_size", 99}, {"db_font_size", 1}});
    CHECK_EQ(readAnalysis(*close).engine.maxHz, 210.0);
    CHECK_EQ(readAnalysis(*close).engine.rangeDb, 3.0f);
    const Display d = readDisplay(*close, false);
    CHECK_EQ(d.maxHz, 300);
    CHECK_EQ(d.rangeDb, 10);
    CHECK_EQ(d.freqFontSize, 16.0);
    CHECK_EQ(d.dbFontSize, 8.0);
}

TEST(fullScreenHasAnOrientationOfItsOwn) {
    const auto horizontal = [](std::vector<Setting> s, bool fullScreen) { return readDisplay(*storeWith(std::move(s)), fullScreen).horizontal; };
    CHECK(!horizontal({{"full_screen_orientation", 0}}, false));
    CHECK(horizontal({{"full_screen_orientation", 0}}, true));
    CHECK(!horizontal({{"orientation", 0}, {"full_screen_orientation", 1}}, true));
    CHECK(horizontal({{"orientation", 0}}, true));                                  // as the panel
    CHECK(horizontal({{"orientation", 0}, {"full_screen_orientation", 7}}, true));   // unknown: the same
    CHECK(!horizontal({{"orientation", 7}}, false));
}

TEST(whatClearsThePicture) {
    const auto with = [](std::vector<Setting> s) { return readDisplay(*storeWith(std::move(s)), false); };
    const Display now = with({});
    CHECK(!Display().misplacedIn(now));                                             // nothing was drawn yet
    CHECK(!now.misplacedIn(now));
    CHECK(now.misplacedIn(with({{"freq_scale", 1}})));
    CHECK(now.misplacedIn(with({{"min_hz", 21}})));
    CHECK(now.misplacedIn(with({{"max_hz", 21000}})));
    CHECK(now.misplacedIn(with({{"orientation", 0}})));
    CHECK(now.misplacedIn(with({{"reverse_scroll", 1}})));
    CHECK(!now.misplacedIn(with({{"colormap", 3}, {"range_db", 90}, {"show_legend", 0}, {"color_mode", 1}, {"freq_font_size", 8}})));
}
