//
//  SpectrogramThemesTests.cpp
//
//  The colors a preset puts into the custom ramp's four wells, against the
//  recorded ones (fixtures/custom_colors.txt, from the system's own conversion
//  to Display P3), and what else it stores.
//

#include "common/tests/Check.h"
#include "spectrogram/SpectrogramThemes.h"
#include <algorithm>
#include <fstream>

using namespace jl::spectrogram::colormap;
using namespace jl::spectrogram::config;

namespace {
std::vector<std::string> stored(jl::SettingsStore& store) { return store.keys("foo_jl_spectrogram."); }
}

TEST(seedsAreTheRecordedOnes) {
    std::ifstream in(JL_FIXTURES "/custom_colors.txt", std::ios::binary);
    int maps = 0, index = 0;
    while (in >> index) {
        CHECK_EQ(index, maps++);
        for (int i = 0; i < kCustomColorCount; ++i) {
            uint32_t color = 0;
            in >> std::hex >> color >> std::dec;
            CHECK_EQ(customColorSeed(index, i), color);
        }
    }
    CHECK_EQ(maps, kMapCount);
}

TEST(customColorsFollowTheDefaultMapUntilStored) {
    const auto store = jl::makeMemorySettings();
    for (int i = 0; i < kCustomColorCount; ++i) CHECK_EQ(customColor(*store, i), customColorSeed(kDefaultColormap, i));
    CHECK(stored(*store).empty());
    store->setInt("foo_jl_spectrogram.custom_color_mid", 0xFF123456);
    CHECK_EQ(customColor(*store, 2), 0xFF123456u);
}

TEST(aPresetStoresItsColors) {
    const auto store = jl::makeMemorySettings();
    applyColormap(*store, kCustomMap);
    applyColormap(*store, kMapCount);
    CHECK(stored(*store).empty());
    applyColormap(*store, 0);
    CHECK_EQ(stored(*store).size(), 4u);   // a general map leaves the panel's colors
    CHECK_EQ(store->getInt("foo_jl_spectrogram.custom_color_peak", 0), customColorSeed(0, 3));
    for (int m = kFirstThemeMap; m < kMapCount; ++m) {
        applyColormap(*store, m);
        const ThemePanel& panel = kThemePanels[m - kFirstThemeMap];
        CHECK_EQ(stored(*store).size(), 8u);
        CHECK_EQ(store->getInt("foo_jl_spectrogram.custom_color_floor", 0), customColorSeed(m, 0));
        CHECK_EQ(store->getInt("foo_jl_spectrogram.bg_color_light", 0), panel.bgLight);
        CHECK_EQ(store->getInt("foo_jl_spectrogram.grid_color_light", 0), panel.gridLight);
        CHECK_EQ(store->getInt("foo_jl_spectrogram.bg_color_dark", 0), panel.bgDark);
        CHECK_EQ(store->getInt("foo_jl_spectrogram.grid_color_dark", 0), panel.gridDark);
    }
}

TEST(theTableOfAStoredMap) {
    const auto store = jl::makeMemorySettings();
    uint32_t lut[kLutSize], want[kLutSize];
    for (int m : {0, 12, kMapCount, -2}) {
        buildLut(*store, m, lut);
        jl::spectrogram::colormap::buildLut(m, want);
        CHECK(std::equal(lut, lut + kLutSize, want));
    }
    store->setInt("foo_jl_spectrogram.custom_color_low", 0xFF00FF00);
    buildLut(*store, kCustomMap, lut);
    const uint32_t colors[] = {customColorSeed(0, 0), 0xFF00FF00, customColorSeed(0, 2), customColorSeed(0, 3)};
    buildCustomLut(colors, want);
    CHECK(std::equal(lut, lut + kLutSize, want));
}
