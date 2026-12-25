#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/GradientBandTable.h"
#include <algorithm>
#include <cmath>
#include <iterator>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace settings {

namespace {

template <class Choices> bool offers(const Choices& choices, int64_t value) {
    return std::find(std::begin(choices), std::end(choices), value) != std::end(choices);
}
int within(SettingsStore& store, const char* key, int fallback, int low, int high) {
    return static_cast<int>(std::clamp<int64_t>(store.getInt(key, fallback), low, high));
}
const char* lockKey(Side side) { return side == Side::Width ? kKeyLockWidth : kKeyLockHeight; }
const char* pointsKey(Side side) { return side == Side::Width ? kKeyLockedWidth : kKeyLockedHeight; }
const char* shareKey(Side side) { return side == Side::Width ? kKeyLockedWidthShare : kKeyLockedHeightShare; }
int64_t lockedPoints(SettingsStore& store, Side side) {
    return store.getInt(pointsKey(side), side == Side::Width ? kDefaultLockedWidth : kDefaultLockedHeight);
}
int64_t shareOf(double length, double screenLength) { return std::llround(length / screenLength * 1e6); }

}  // namespace

SeekbarSettings SeekbarSettings::read(SettingsStore& store) {
    SeekbarSettings s;
    const int64_t style = store.getInt(kKeyWaveformStyle, kDefaultStyle);
    s.style = style >= 0 && style < StyleCount ? static_cast<int>(style) : kDefaultStyle;
    const int64_t channels = store.getInt(kKeyDisplayMode, kDefaultChannelMode);
    s.mono = channels == ChannelsMono;
    s.split = channels == ChannelsSplit;
    s.shadePlayed = store.getBool(kKeyShadePlayedPortion, kDefaultShadePlayedPortion);
    s.playedDimming = within(store, kKeyPlayedDimming, kDefaultPlayedDimming, 0, 100) / 100.0;
    s.cursorEffect = cursorEffectFromStored(store.getInt(kKeyCursorEffect, kDefaultCursorEffect));
    s.bpmSync = store.getBool(kKeyBpmSync, kDefaultBpmSync);
    s.cursorTime = store.getBool(kKeyCursorTime, kDefaultCursorTime);
    // Cut to 32 bits before it is looked up, as it always was
    s.gradientBands = static_cast<int>(store.getInt(kKeyGradientBands, kDefaultGradientBands));
    if (!offers(kGradientBandValues, s.gradientBands)) s.gradientBands = kDefaultGradientBands;
    s.bodyTintStrength = kBodyTintStrength[within(store, kKeyBodyTint, kDefaultBodyTint, BodyTintOff, BodyTintStrong)];
    s.hoverReadout = store.getBool(kKeyHoverReadout, kDefaultHoverReadout);
    s.readoutPosition = within(store, kKeyReadoutPosition, kDefaultReadoutPosition, ReadoutFollowsMouse, ReadoutBottomRight);
    s.summaryMode = within(store, kKeySummaryMode, kDefaultSummaryMode, SummaryOff, SummaryAlways);
    s.clipMarkers = store.getBool(kKeyClipMarkers, kDefaultClipMarkers);
    s.clipMarkerOpacity = within(store, kKeyClipMarkerOpacity, kDefaultClipMarkerOpacity, kMinClipMarkerOpacity,
                                 kMaxClipMarkerOpacity) / 100.0;
    const int64_t textSize = store.getInt(kKeyTextSize, kDefaultTextSize);
    s.textSize = offers(kTextSizes, textSize) ? static_cast<int>(textSize) : kDefaultTextSize;
    s.timeRuler = store.getBool(kKeyTimeRuler, kDefaultTimeRuler);
    s.levelScale = store.getBool(kKeyLevelScale, kDefaultLevelScale);
    s.glassBackground = store.getBool(kKeyGlassBackground, kDefaultGlassBackground);
    s.zoomEnabled = store.getBool(kKeyZoomEnabled, kDefaultZoomEnabled);
    s.phraseMarkers = store.getBool(kKeyPhraseMarkers, kDefaultPhraseMarkers);
    s.phraseLength = store.getInt(kKeyPhraseLength, kDefaultPhraseLength) == 16 ? 16 : 32;
    s.phraseBreakColours = store.getBool(kKeyPhraseBreakColours, kDefaultPhraseBreakColours);
    s.phraseFollowGrid = store.getBool(kKeyPhraseFollowGrid, kDefaultPhraseFollowGrid);
    s.controlsMode = within(store, kKeyControlsMode, kDefaultControlsMode, ControlsNone, ControlsAnalytics);
    s.zoomFollow = within(store, kKeyZoomFollow, kDefaultZoomFollow, FollowNone, FollowCentre);
    const int64_t beats = store.getInt(kKeyBeatSize, kDefaultBeatSize);
    s.beatSize = offers(kBeatSizeChoices, beats) ? static_cast<int>(beats) : kDefaultBeatSize;
    s.snapToBeat = store.getBool(kKeySnapToBeat, kDefaultSnapToBeat);
    return s;
}

ColourPair readColours(SettingsStore& store, bool dark) {
    ColourPair c;
    c.wave = static_cast<uint32_t>(dark ? store.getInt(kKeyWaveColorDark, kDefaultWaveColorDark)
                                        : store.getInt(kKeyWaveColorLight, kDefaultWaveColorLight));
    c.background = static_cast<uint32_t>(dark ? store.getInt(kKeyBgColorDark, kDefaultBgColorDark)
                                              : store.getInt(kKeyBgColorLight, kDefaultBgColorLight));
    return c;
}

bool zoomDetailEnabled(SettingsStore& store) {
    return store.getBool(kKeyZoomEnabled, kDefaultZoomEnabled) && store.getBool(kKeyZoomDetail, kDefaultZoomDetail);
}

bool mixerOn(SettingsStore& store) { return store.getInt(kKeyControlsMode, kDefaultControlsMode) == ControlsMixer; }

bool wantsBeatGrid(SettingsStore& store) {
    if (store.getBool(kKeyPhraseMarkers, kDefaultPhraseMarkers) || mixerOn(store)) return true;
    if (!store.getBool(kKeyBpmSync, kDefaultBpmSync) || !store.getBool(kKeyShadePlayedPortion, kDefaultShadePlayedPortion)) {
        return false;
    }
    return cursorEffectSyncsToBeat(cursorEffectFromStored(store.getInt(kKeyCursorEffect, kDefaultCursorEffect)));
}

bool isLocked(SettingsStore& store, Side side) {
    return store.getBool(lockKey(side), false) && lockedPoints(store, side) >= minimumLength(side);
}

double lockedLength(SettingsStore& store, Side side, double screenLength) {
    const double minimum = minimumLength(side);
    const double points = static_cast<double>(lockedPoints(store, side));
    if (!store.getBool(kKeyLockRelative, kDefaultLockRelative) || !(screenLength > 0)) return std::max(minimum, points);
    int64_t share = store.getInt(shareKey(side), 0);
    if (share <= 0) {
        share = shareOf(points, screenLength);
        store.setInt(shareKey(side), share);
    }
    return std::max(minimum, std::round(static_cast<double>(share) / 1e6 * screenLength));
}

void lockLength(SettingsStore& store, Side side, double length, double screenLength) {
    store.setBool(lockKey(side), true);
    store.setInt(pointsKey(side), static_cast<int64_t>(length));
    store.setInt(shareKey(side), screenLength > 0 ? shareOf(length, screenLength) : 0);
}

void unlockLength(SettingsStore& store, Side side) { store.setBool(lockKey(side), false); }

}  // namespace settings
JL_COMPONENT_END
