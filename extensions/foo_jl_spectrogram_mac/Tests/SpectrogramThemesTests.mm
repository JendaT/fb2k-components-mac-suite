//
//  SpectrogramThemesTests.mm
//  foo_jl_spectrogram_mac
//
//  The colors a preset puts into the custom ramp's four wells, against the
//  recorded ones (core/spectrogram/tests/fixtures/custom_colors.txt), and
//  what else it stores.
//  Run with JL_RECORD=1 to write the file again.
//

#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "../src/Core/SpectrogramThemes.h"
#include <cstdlib>
#include <fstream>

__asm__(".linker_option \"-framework\", \"CoreGraphics\"");

using namespace spectrogram_colormap;
using namespace spectrogram_config;

namespace {
std::string fixture() {
    const std::string here = __FILE__;
    return here.substr(0, here.rfind('/')) + "/../../../core/spectrogram/tests/fixtures/custom_colors.txt";
}
std::map<std::string, int64_t>& stored() { return fb2k::configStore::get()->values; }
}

TEST(seedsAreTheRecordedOnes) {
    if (std::getenv("JL_RECORD")) {
        std::ofstream out(fixture(), std::ios::binary);
        for (int m = 0; m < kMapCount; ++m) {
            out << m << std::hex;
            for (int i = 0; i < kCustomColorCount; ++i) out << ' ' << customColorSeed(m, i);
            out << std::dec << '\n';
        }
    }
    std::ifstream in(fixture(), std::ios::binary);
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
    stored().clear();
    for (int i = 0; i < kCustomColorCount; ++i) CHECK_EQ(customColor(i), customColorSeed(kDefaultColormap, i));
    CHECK(stored().empty());
    stored()["foo_jl_spectrogram.custom_color_mid"] = 0xFF123456;
    CHECK_EQ(customColor(2), 0xFF123456u);
}

TEST(aPresetStoresItsColors) {
    stored().clear();
    applyColormapToConfig(kCustomMap);
    applyColormapToConfig(kMapCount);
    CHECK(stored().empty());
    applyColormapToConfig(0);
    CHECK_EQ(stored().size(), 4u);   // a general map leaves the panel's colors
    CHECK_EQ(stored()["foo_jl_spectrogram.custom_color_peak"], customColorSeed(0, 3));
    for (int m = kFirstThemeMap; m < kMapCount; ++m) {
        applyColormapToConfig(m);
        const ThemePanel& panel = kThemePanels[m - kFirstThemeMap];
        CHECK_EQ(stored().size(), 8u);
        CHECK_EQ(stored()["foo_jl_spectrogram.custom_color_floor"], customColorSeed(m, 0));
        CHECK_EQ(stored()["foo_jl_spectrogram.bg_color_light"], panel.bgLight);
        CHECK_EQ(stored()["foo_jl_spectrogram.grid_color_light"], panel.gridLight);
        CHECK_EQ(stored()["foo_jl_spectrogram.bg_color_dark"], panel.bgDark);
        CHECK_EQ(stored()["foo_jl_spectrogram.grid_color_dark"], panel.gridDark);
    }
}
