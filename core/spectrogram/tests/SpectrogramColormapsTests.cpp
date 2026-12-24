//
//  SpectrogramColormapsTests.cpp
//
//  Unit tests for the color ramps and their lookup tables.
//

#include "common/Colour.h"
#include "common/tests/Check.h"
#include "spectrogram/SpectrogramColormaps.h"
#include <cstdlib>
#include <fstream>
#include <string>

using namespace jl::spectrogram::colormap;

TEST(everyMap) {
    for (int m = 0; m < kMapCount; ++m) {
        const Map& map = kMaps[m];
        jl::test::current = map.name;

        CHECK(map.count >= 2);   // at least two stops
        CHECK_NEAR(map.stops[0].pos, 0.0, 0.001);   // first stop at 0
        CHECK_NEAR(map.stops[map.count - 1].pos, 1.0, 0.001);   // last stop at 1
        for (int i = 1; i < map.count; ++i) {
            CHECK(map.stops[i].pos > map.stops[i - 1].pos);   // stops ascend
        }

        uint32_t lut[kLutSize];
        buildLut(m, lut);
        CHECK_EQ(lut[0], 0xFF000000u | map.stops[0].rgb);   // floor is the first stop
        CHECK_EQ(lut[kLutSize - 1], 0xFF000000u | map.stops[map.count - 1].rgb);   // top is the last stop
        for (int i = 0; i < kLutSize; ++i) {
            CHECK_EQ(lut[i] >> 24, 0xFF);   // opaque
        }
    }
}

TEST(interpolation) {
    // Grayscale is a single black-to-white segment: the midpoint is mid gray.
    const Map& gray = kMaps[kFirstThemeMap - 1];
    CHECK(std::string(gray.name) == "Grayscale");   // grayscale is the last map before the themes
    CHECK_EQ(colorAt(gray, 0.5f), 0xFF808080u);   // midpoint of black to white
    CHECK_EQ(colorAt(gray, -1.0f), 0xFF000000u);   // below range clamps to the floor
    CHECK_EQ(colorAt(gray, 2.0f), 0xFFFFFFFFu);   // above range clamps to the top
}

TEST(themes) {
    CHECK(std::string(kMaps[kFirstThemeMap].name) == "Default (Blue)");   // theme maps start at kFirstThemeMap
    for (int m = kFirstThemeMap; m < kMapCount; ++m) {
        // Each theme ramp rises from its background: the floor is darker than the top.
        const uint32_t lo = kMaps[m].stops[0].rgb, hi = kMaps[m].stops[kMaps[m].count - 1].rgb;
        auto luma = [](uint32_t c) { return 0.2126 * ((c >> 16) & 0xFF) + 0.7152 * ((c >> 8) & 0xFF) + 0.0722 * (c & 0xFF); };
        CHECK(luma(lo) < 60.0 && luma(hi) > 180.0);  // Nord and Dracula sit near 50
    }
}

TEST(custom) {
    // Seeding the custom ramp from a preset reproduces the preset at its stops.
    for (int m = 0; m < kMapCount; ++m) {
        uint32_t colors[kCustomColorCount], lut[kLutSize];
        for (int i = 0; i < kCustomColorCount; ++i) colors[i] = 0xFF000000u | customColorFromMap(m, i);
        buildCustomLut(colors, lut);
        CHECK_EQ(lut[0], colors[0]);   // floor is the floor color
        CHECK_EQ(lut[kLutSize - 1], colors[kCustomColorCount - 1]);   // top is the peak color
        CHECK_EQ(colors[0], 0xFF000000u | kMaps[m].stops[0].rgb);   // floor sampled from the preset
    }
    uint32_t twoTone[kCustomColorCount] = {0xFF000000u, 0xFF000000u, 0xFFFFFFFFu, 0xFFFFFFFFu}, lut2[kLutSize];
    buildCustomLut(twoTone, lut2);
    CHECK_EQ(lut2[50], 0xFF000000u);   // flat between two equal stops
    CHECK_EQ(lut2[220], 0xFFFFFFFFu);   // flat above the mid stop
    CHECK((lut2[134] & 0xFF) > 0x40 && (lut2[134] & 0xFF) < 0xC0);   // ramps between low and mid
}

TEST(accent) {
    auto mapIndex = [](const char* name) {
        for (int m = 0; m < kMapCount; ++m) if (std::string(kMaps[m].name) == name) return m;
        return -1;
    };
    uint32_t lutA[kLutSize];
    buildLut(mapIndex("Grayscale"), lutA);
    CHECK_EQ(accentColor(lutA), 0xFFFFFFFFu);   // colorless map: its top
    buildLut(mapIndex("Inferno"), lutA);
    {
        const uint32_t a = accentColor(lutA);
        CHECK(((a >> 16) & 0xFF) > 0xE0 && (a & 0xFF) < 0x60);   // Inferno: a saturated orange-yellow, not its pale top
    }
    buildLut(mapIndex("P3 amber"), lutA);
    {
        // The accent stop (0.85) falls between two table entries: within 2 per channel.
        const uint32_t a = accentColor(lutA), want = 0xFFFFB000u;
        bool close = true;
        for (int shift = 0; shift <= 16; shift += 8) {
            close = close && std::abs((int)((a >> shift) & 0xFF) - (int)((want >> shift) & 0xFF)) <= 2;
        }
        CHECK(close);   // theme ramp: the theme accent
    }
}

TEST(colorSpace) {
    CHECK(isDisplayP3Map(kCustomMap));   // custom ramp is P3 (user colors)
    CHECK(!isDisplayP3Map(0) && !isDisplayP3Map(kFirstThemeMap - 1));   // general-purpose maps are sRGB
    CHECK(isDisplayP3Map(kFirstThemeMap) && isDisplayP3Map(kMapCount - 1));   // theme ramps are P3 (theme colors)
}

TEST(badIndex) {
    uint32_t first[kLutSize], fallback[kLutSize];
    buildLut(0, first);
    buildLut(-3, fallback);
    CHECK_EQ(fallback[100], first[100]);   // negative index falls back to the first map
    buildLut(kMapCount, fallback);
    CHECK_EQ(fallback[200], first[200]);   // index past the end falls back to the first map
    // A known defect, recorded as it is: that first map is sRGB, but the index counts as a theme ramp's.
    CHECK(!isDisplayP3Map(0));
    CHECK(isDisplayP3Map(kMapCount));
}

// The four custom colors each map gives, as recorded from the system's own conversion to Display P3.
TEST(seededCustomColors) {
    std::ifstream file(JL_FIXTURES "/custom_colors.txt", std::ios::binary);
    int maps = 0, index = 0;
    while (file >> index) {
        CHECK_EQ(index, maps++);
        for (int i = 0; i < kCustomColorCount; ++i) {
            uint32_t want = 0;
            file >> std::hex >> want >> std::dec;
            const jl::Argb color{0xFF000000u | customColorFromMap(index, i)};
            const jl::Colour stored{color.rgba(), isDisplayP3Map(index) ? jl::ColourSpace::DisplayP3 : jl::ColourSpace::Srgb};
            CHECK_EQ(jl::Argb::from(jl::toDisplayP3(stored)).value, want);
        }
    }
    CHECK_EQ(maps, kMapCount);
}
