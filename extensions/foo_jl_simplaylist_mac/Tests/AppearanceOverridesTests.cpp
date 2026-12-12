//
//  AppearanceOverridesTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for the Appearance page's values: what is "set", the clamps, equality and the row height a font asks for.
//  Pure C++, compiled standalone; run by Scripts/run_tests.sh.
//

#include "../src/Core/AppearanceOverrides.h"
#include "TestHarness.h"

using namespace simplaylist;

int main() {
    g_context = "defaults";
    const AppearanceOverrides none;
    CHECK(!none.any(), "nothing set draws as before");
    CHECK(none == AppearanceOverrides(), "equal to itself");
    CHECK(!colorIsSet(0), "0 is not set");
    CHECK(!colorIsSet(0x00FFFFFFu), "no alpha is not set");
    CHECK(colorIsSet(0x01000000u), "any alpha is");

    g_context = "any and equality, one change each";
    for (int i = 0; i < kColorRoleCount; i++) {
        AppearanceOverrides light, dark;
        light.light[i] = 0xFF112233u;
        dark.dark[i] = 0xFF112233u;
        CHECK(light.any() && dark.any(), "a colour is something");
        CHECK(light != none && dark != none && light != dark, "each pair and role counts");
        CHECK_EQ(light.color((ColorRole)i, false), 0xFF112233u, "light read back");
        CHECK_EQ(dark.color((ColorRole)i, true), 0xFF112233u, "dark read back");
        CHECK_EQ(light.color((ColorRole)i, true), 0u, "the other pair is untouched");
    }
    for (int i = 0; i < kFontRoleCount; i++) {
        AppearanceOverrides a;
        a.fontSize[i] = 14;
        CHECK(a.any() && a != none, "a font size is something");
        CHECK_EQ(a.font((FontRole)i), 14, "font read back");
    }
    AppearanceOverrides mode;
    mode.colorMode = kColorModeDark;
    CHECK(mode.any() && mode != none, "a colour mode is something");

    g_context = "font size clamp";
    CHECK_EQ(clampedFontSize(FontRole::TrackText, 0), 0, "automatic");
    CHECK_EQ(clampedFontSize(FontRole::TrackText, -5), 0, "negative is automatic");
    CHECK_EQ(clampedFontSize(FontRole::TrackText, 3), kMinFontSize, "raised to the least");
    CHECK_EQ(clampedFontSize(FontRole::TrackText, 13), 13, "in range");
    CHECK_EQ(clampedFontSize(FontRole::TrackText, 99), kMaxFontSize, "cut to the most");
    CHECK_EQ(clampedFontSize(FontRole::AlbumHeader, 24), 24, "headers go to the most too");
    CHECK_EQ(clampedFontSize(FontRole::ColumnHeader, 24), kMaxColumnHeaderFontSize, "the column header bar's is lower");
    CHECK_EQ(clampedFontSize(FontRole::Details, 24), 24, "the details go to the most too");
    CHECK_EQ((int)FontRole::Details, kFontRoleCount - 1, "the details are the last role: stored indices keep their meaning");
    CHECK_EQ((int)FontRole::TrackText, 0, "the track text is still the first");

    g_context = "colour mode clamp";
    CHECK_EQ(clampedColorMode(0), kColorModeSystem, "system");
    CHECK_EQ(clampedColorMode(1), kColorModeLight, "light");
    CHECK_EQ(clampedColorMode(2), kColorModeDark, "dark");
    CHECK_EQ(clampedColorMode(7), kColorModeSystem, "unknown is system");
    CHECK_EQ(clampedColorMode(-1), kColorModeSystem, "negative is system");

    g_context = "row height for a font";
    CHECK_DOUBLE_EQ(rowHeightForFont(22, 0), 22, "automatic asks for nothing");
    CHECK_DOUBLE_EQ(rowHeightForFont(22, 13), 22, "the default font fits");
    CHECK_DOUBLE_EQ(rowHeightForFont(22, 8), 22, "a small font never shrinks it");
    CHECK_DOUBLE_EQ(rowHeightForFont(22, 20), 29, "a larger one grows it");
    CHECK_DOUBLE_EQ(rowHeightForFont(rowHeightForFont(22, 16), 20), 29, "the largest of two");
    AppearanceOverrides both;
    both.fontSize[(int)FontRole::TrackText] = 13;
    both.fontSize[(int)FontRole::Details] = 22;
    CHECK_DOUBLE_EQ(rowHeightForFont(rowHeightForFont(22, both.font(FontRole::TrackText)), both.font(FontRole::Details)), 31,
                    "a larger detail font sets the row, the track text separate from it");

    TEST_MAIN_END();
}
