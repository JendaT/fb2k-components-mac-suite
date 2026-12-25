//
//  SeekbarSettingsTests.cpp
//  foo_wave_seekbar_mac
//
//  Reading the settings: the defaults, values outside their choices and
//  ranges, the colours by appearance, when the beat grid and the fine detail
//  are wanted, locked sizes on one screen and the next, and the themes. The
//  Mac's ViewReferenceTests compares every key's values with recorded ones.
//

#include "TestHarness.h"
#include "wave_seekbar/WaveformThemes.h"
#include <map>

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;

namespace {

struct Store {
    std::unique_ptr<SettingsStore> made = makeMemorySettings();
    Store(std::map<std::string, int64_t> values = {}) {
        for (const auto& [key, value] : values) made->setInt(key, value);
    }
    operator SettingsStore&() const { return *made; }
    int64_t operator[](const char* key) const { return made->getInt(key, -999); }
};

void testDefaults() {
    g_context = "defaults";
    const SeekbarSettings s = SeekbarSettings::read(Store());
    CHECK_EQ(s.style, StyleTwoTone, "style");
    CHECK(!s.mono && !s.split, "stereo");
    CHECK(s.shadePlayed && s.playedDimming == 0.25, "the played part a quarter darker");
    CHECK_EQ(s.cursorEffect, CursorEffectNone, "cursor effect");
    CHECK(!s.bpmSync && !s.cursorTime, "no beat sync, no time chip");
    CHECK_EQ(s.gradientBands, 8, "bands");
    CHECK(s.bodyTintStrength == 0.0f, "no tint");
    CHECK(s.hoverReadout && s.readoutPosition == ReadoutFollowsMouse, "readout at the mouse");
    CHECK_EQ(s.summaryMode, SummaryOnHover, "summary");
    CHECK(s.clipMarkers && s.clipMarkerOpacity == 0.67, "clip markers");
    CHECK_EQ(s.textSize, 14, "text size");
    CHECK(!s.timeRuler && s.levelScale && !s.glassBackground, "level scale only, opaque");
    CHECK(s.zoomEnabled && s.zoomFollow == FollowNone, "zoom that doesn't follow");
    CHECK(!s.phraseMarkers && s.phraseLength == 32 && s.phraseBreakColours && s.phraseFollowGrid, "phrases");
    CHECK_EQ(s.controlsMode, ControlsNone, "controls");
    CHECK(s.beatSize == 4 && s.snapToBeat, "four beats, snapping");
    const ColourPair light = readColours(Store(), false), dark = readColours(Store(), true);
    CHECK(light.wave == 0xFF3C434B && light.background == 0xFFF4F5F6, "light colours");
    CHECK(dark.wave == 0xFFE6EDF2 && dark.background == 0xFF0F1113, "dark colours");
}

void testBadValues() {
    g_context = "values nobody offers";
    const auto read = [](const char* key, int64_t value) { return SeekbarSettings::read(Store({{key, value}})); };
    CHECK_EQ(read(kKeyWaveformStyle, StyleCount).style, StyleTwoTone, "a style of a later version");
    CHECK_EQ(read(kKeyWaveformStyle, -1).style, StyleTwoTone, "a negative style");
    CHECK_EQ(read(kKeyCursorEffect, CursorEffectTrail).cursorEffect, CursorEffectGradient, "a retired effect");
    CHECK_EQ(read(kKeyCursorEffect, 99).cursorEffect, CursorEffectNone, "an unknown effect");
    CHECK(read(kKeyPlayedDimming, 250).playedDimming == 1.0, "dimming ends at 100");
    CHECK(read(kKeyClipMarkerOpacity, 1).clipMarkerOpacity == 0.2, "opacity begins at 20");
    CHECK_EQ(read(kKeyGradientBands, 7).gradientBands, 8, "bands not on offer");
    CHECK_EQ(read(kKeyGradientBands, (int64_t(1) << 32) + 16).gradientBands, 16, "bands are cut to 32 bits first");
    CHECK_EQ(read(kKeyTextSize, (int64_t(1) << 32) + 16).textSize, 14, "the text size isn't");
    CHECK_EQ(read(kKeyPhraseLength, 8).phraseLength, 32, "phrases of 16 or 32");
    CHECK_EQ(read(kKeyBeatSize, 3).beatSize, 4, "a beat size not on offer");
    CHECK_EQ(read(kKeyControlsMode, 9).controlsMode, ControlsAnalytics, "controls end at the last");
    CHECK_EQ(read(kKeyZoomFollow, -5).zoomFollow, FollowNone, "following begins at the first");
}

void testWanted() {
    g_context = "beat grid";
    const auto wants = [](std::map<std::string, int64_t> values) { return wantsBeatGrid(Store(std::move(values))); };
    CHECK(!wants({}), "not by default");
    CHECK(wants({{kKeyPhraseMarkers, 1}}), "for phrase markers");
    CHECK(wants({{kKeyControlsMode, ControlsMixer}}), "for the mixer");
    CHECK(!wants({{kKeyControlsMode, ControlsAnalytics}}), "not for analytics");
    CHECK(!wants({{kKeyBpmSync, 1}}), "sync without an effect");
    CHECK(wants({{kKeyBpmSync, 1}, {kKeyCursorEffect, CursorEffectGlow}}), "for a synced effect");
    CHECK(!wants({{kKeyBpmSync, 1}, {kKeyCursorEffect, CursorEffectGlow}, {kKeyShadePlayedPortion, 0}}), "that is drawn");
    CHECK(!wants({{kKeyBpmSync, 1}, {kKeyCursorEffect, CursorEffectParticles}}), "sparks follow the music itself");
    CHECK(!wants({{kKeyCursorEffect, CursorEffectGlow}}), "an effect without sync");

    g_context = "fine detail and mixer";
    CHECK(!zoomDetailEnabled(Store()), "detail is off by default");
    CHECK(zoomDetailEnabled(Store({{kKeyZoomDetail, 1}})), "on");
    CHECK(!zoomDetailEnabled(Store({{kKeyZoomDetail, 1}, {kKeyZoomEnabled, 0}})), "not without zoom");
    CHECK(mixerOn(Store({{kKeyControlsMode, ControlsMixer}})) && !mixerOn(Store()), "the mixer");
}

void testLocks() {
    g_context = "locked sizes";
    CHECK(!isLocked(Store(), Side::Width), "not locked");
    CHECK(isLocked(Store({{kKeyLockWidth, 1}}), Side::Width), "at the default length");
    CHECK(!isLocked(Store({{kKeyLockWidth, 1}, {kKeyLockedWidth, 99}}), Side::Width), "too narrow to be meant");
    CHECK(isLocked(Store({{kKeyLockHeight, 1}, {kKeyLockedHeight, 40}}), Side::Height), "the lowest height");
    CHECK(!isLocked(Store({{kKeyLockWidth, 1}}), Side::Height), "each side for itself");

    const Store store;
    lockLength(store, Side::Width, 500.9, 2000.0);
    CHECK_EQ(store[kKeyLockWidth], 1, "locked");
    CHECK_EQ(store[kKeyLockedWidth], 500, "whole points");
    CHECK_EQ(store[kKeyLockedWidthShare], 250450, "the share of the exact length");
    CHECK(lockedLength(store, Side::Width, 2000.0) == 501.0, "on this screen");
    CHECK(lockedLength(store, Side::Width, 1000.0) == 250.0, "half as much on half the screen");
    CHECK(lockedLength(store, Side::Width, 200.0) == 100.0, "never below the minimum");
    CHECK(lockedLength(store, Side::Width, 0.0) == 500.0, "without a screen the points");
    store.made->setBool(kKeyLockRelative, false);
    CHECK(lockedLength(store, Side::Width, 1000.0) == 500.0, "the points when it doesn't follow");
    unlockLength(store, Side::Width);
    CHECK_EQ(store[kKeyLockWidth], 0, "unlocked");
    CHECK_EQ(store[kKeyLockedWidth], 500, "the length is kept");

    lockLength(store, Side::Height, 90.0, 0.0);
    CHECK_EQ(store[kKeyLockedHeightShare], 0, "no share without a screen");
    store.made->setBool(kKeyLockRelative, true);
    CHECK(lockedLength(store, Side::Height, 900.0) == 90.0, "then the share of the first screen");
    CHECK_EQ(store[kKeyLockedHeightShare], 100000, "which is stored");
}

void testThemes() {
    g_context = "themes";
    CHECK_EQ(kThemeCount, 15, "count");
    for (int i = 0; i < kThemeCount; ++i) {
        const Store store;
        applyTheme(store, i);
        // Without a choice the stored colours are the default theme's
        CHECK_EQ(matchingTheme(store), i == 0 ? 13 : i, kThemes[i].name);
    }
    const Store store;
    applyTheme(store, 3);
    applyTheme(store, 0);
    applyTheme(store, kThemeCount);
    CHECK_EQ(matchingTheme(store), 3, "Custom and unknown ones change nothing");
    store.made->setInt(kKeyBgColorDark, 0xFF000000);
    CHECK_EQ(matchingTheme(store), 0, "a colour of one's own is Custom");
}

}  // namespace

int main() {
    testDefaults();
    testBadValues();
    testWanted();
    testLocks();
    testThemes();
    TEST_MAIN_END();
}
