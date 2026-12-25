//
//  SpectrumConfig.h
//  foo_jl_spectrum_mac
//
//  Configuration GUIDs, keys, and fb2k::configStore accessors. The enums and
//  defaults are in core/spectrum/SpectrumSettings.h.
//  Config is persisted via fb2k::configStore (cfg_var does not persist on macOS v2).
//

#pragma once

#include "../fb2k_sdk.h"
#include "spectrum/FilterBank.h"
#include "spectrum/SpectrumSettings.h"
#include <cmath>
#include <algorithm>
#include <vector>

namespace filterbank = jl::spectrum::filterbank;

namespace spectrum_config {
using namespace jl::spectrum;

// Preferences page GUID (shared by page registration and "open preferences" actions)
static const GUID guid_preferences_page = {
    0x2F9A7C41, 0x8B3D, 0x4E62,
    {0xA1, 0x05, 0x9D, 0x77, 0x3C, 0x18, 0x6E, 0x2A}
};

// --- Config keys (stored under kConfigPrefix) ---
static const char* const kConfigPrefix     = "foo_jl_spectrum.";
static const char* const kKeyBarCount       = "bar_count";
static const char* const kKeyFftSize        = "fft_size";
static const char* const kKeyBarStyle       = "bar_style";
static const char* const kKeyFreqScale      = "freq_scale";
static const char* const kKeyDrawMode       = "draw_mode";
static const char* const kKeyCurveStyle     = "curve_style";
static const char* const kKeyColorBarBrightness = "color_bar_brightness";
static const char* const kKeyOrientation    = "orientation";
static const char* const kKeyStereoMode     = "stereo_mode";
static const char* const kKeyWindow         = "window";
static const char* const kKeyCurveOctaveFraction = "curve_octave_fraction";
static const char* const kKeyAnalysis       = "analysis";              // Analysis
static const char* const kKeyFilterBankFraction = "filter_bank_fraction";  // bands per octave
static const char* const kKeyMinHz          = "min_hz";
static const char* const kKeyMaxHz          = "max_hz";
static const char* const kKeyGapPercent     = "gap_percent";
static const char* const kKeySmoothing      = "smoothing";
static const char* const kKeySmoothingMode  = "smoothing_mode";
static const char* const kKeyRmsMs          = "rms_ms";
static const char* const kKeySlopeTenths    = "slope_tenths";
static const char* const kKeyShadowFallSpeed = "shadow_fall_speed";
static const char* const kKeyPeakFallSpeed   = "peak_fall_speed";  // up to 0.3.0: 0-100 gravity, read only to migrate
static const char* const kKeyPeakFallDbPerSec = "peak_fall_db_s";
static const char* const kKeyPeakHoldMs      = "peak_hold_ms";
static const char* const kKeyPeakHold       = "peak_hold";
static const char* const kKeyTopDb          = "top_db";
static const char* const kKeyRangeDb        = "range_db";
static const char* const kKeyShowDbGuides   = "show_db_guides";
static const char* const kKeyShowFreqAxis   = "show_freq_axis";
static const char* const kKeyShowLegend     = "show_legend";
static const char* const kKeyShadowFill     = "shadow_fill";
static const char* const kKeyGridOpacity    = "grid_opacity";
static const char* const kKeyGridColorLight = "grid_color_light";
static const char* const kKeyGridColorDark  = "grid_color_dark";
static const char* const kKeyTheme          = "color_theme";
static const char* const kKeyGlassBackground = "glass_background";
static const char* const kKeyColorMode      = "color_mode";   // ColorMode: which colour pair is drawn
static const char* const kKeyBarColorLight  = "bar_color_light";
static const char* const kKeyBgColorLight   = "bg_color_light";
static const char* const kKeyBarColorDark   = "bar_color_dark";
static const char* const kKeyBgColorDark    = "bg_color_dark";

// Notification posted when preferences change so live views can reload.
// Guarded so this header stays includable from pure C++ translation units.
#ifdef __OBJC__
static NSString* const kSettingsChangedNotification = @"SpectrumAnalyzerSettingsChanged";
#endif

// --- configStore accessors ---
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        return store->getConfigInt(fullKey.c_str(), defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigInt(const char* key, int64_t value) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        store->setConfigInt(fullKey.c_str(), value);
    } catch (...) {
    }
}

inline bool getConfigBool(const char* key, bool defaultVal) {
    return getConfigInt(key, defaultVal ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// RMS averaging time in ms. Up to 0.3.0 RMS mode had no key of its own and read
// "smoothing" at 2 ms per step; a user who picked RMS there keeps that time
// until they move the slider, everyone else starts at the default.
inline int getRmsMs() {
    int64_t ms = getConfigInt(kKeyRmsMs, -1);
    if (ms < 0) {
        ms = getConfigInt(kKeySmoothingMode, -1) == SmoothingRms
            ? getConfigInt(kKeySmoothing, 60) * 2   // 60 was the 0.3.0 default
            : kDefaultRmsMs;
    }
    return (int)std::max<int64_t>(0, std::min<int64_t>(ms, kMaxRmsMs));
}

// Peak line fall rate in dB/s. Up to 0.3.0 the peak fell with accelerating
// "gravity" set by a 0-100 speed; a stored speed converts to the steady rate
// that covers the same first 20 dB in the same time.
inline int getPeakFallDbPerSec() {
    int64_t rate = getConfigInt(kKeyPeakFallDbPerSec, -1);
    if (rate < 0) {
        const int64_t speed = getConfigInt(kKeyPeakFallSpeed, -1);
        if (speed >= 0) {
            const double range = kDisplayCeilDb - kDisplayFloorDb;
            const double gravityDb = (0.0001 + speed / 100.0 * 0.0027) * range;  // dB per 1/60 s frame^2
            const double frames = std::sqrt(2.0 * 20.0 / gravityDb);
            rate = std::lround(20.0 * 60.0 / frames);
        } else {
            rate = kDefaultPeakFallDbPerSec;
        }
    }
    return (int)std::max<int64_t>(kMinPeakFallDbPerSec, std::min<int64_t>(rate, kMaxPeakFallDbPerSec));
}

// Display window: the level at the top and the dB span down to the bottom.
// Shared by the analyzer (scaling) and the view (dB guides) so they line up.
inline int getTopDb() {
    return (int)std::max<int64_t>(kMinTopDb, std::min<int64_t>(getConfigInt(kKeyTopDb, kDefaultTopDb), kMaxTopDb));
}

inline int getRangeDb() {
    const int64_t range = getConfigInt(kKeyRangeDb, kDefaultRangeDb);
    for (int choice : kRangeDbChoices) {
        if (range == choice) return choice;
    }
    return kDefaultRangeDb;
}

// FFT window type, limited to the known windows.
inline int getWindowType() {
    return getConfigInt(kKeyWindow, kDefaultWindow) == WindowBlackmanHarris ? WindowBlackmanHarris : WindowHann;
}

// Colour mode, limited to the known modes.
inline int getColorMode() {
    const int64_t mode = getConfigInt(kKeyColorMode, kDefaultColorMode);
    return mode >= ColorModeSystem && mode <= ColorModeDark ? (int)mode : kDefaultColorMode;
}

// Curve detail as an octave fraction (0 = full detail), limited to the choices.
inline int getCurveOctaveFraction() {
    const int64_t fraction = getConfigInt(kKeyCurveOctaveFraction, kDefaultCurveOctaveFraction);
    for (int choice : kCurveOctaveFractions) {
        if (fraction == choice) return choice;
    }
    return kDefaultCurveOctaveFraction;
}

// Analysis method, limited to the known ones.
inline int getAnalysis() {
    return getConfigInt(kKeyAnalysis, kDefaultAnalysis) == AnalysisFilterBank ? AnalysisFilterBank : AnalysisFft;
}

// Filter-bank bands per octave, limited to the choices.
inline int getFilterBankFraction() {
    const int64_t fraction = getConfigInt(kKeyFilterBankFraction, kDefaultFilterBankFraction);
    for (int choice : kFilterBankFractions) {
        if (fraction == choice) return choice;
    }
    return kDefaultFilterBankFraction;
}

// What the panel draws, worked out from the stored settings. The controller
// (analyzer settings), the view (layout, axis, labels) and the preferences
// (which rows apply) all read it, so they agree on the filter bank's Bars
// mode, where bars are bands rather than slices of the axis.
struct DisplaySettings {
    int analysis = kDefaultAnalysis;            // Analysis
    int bandFraction = kDefaultFilterBankFraction;
    int drawMode = kDefaultDrawMode;            // DrawModeBars or DrawModeCurve
    int freqScale = kDefaultFreqScale;          // the scale drawn
    bool fixedScale = false;                    // the Frequency scale setting does not apply
    bool autoBars = false;                      // the bar or point count follows the view size
    int barCount = kDefaultBarCount;            // otherwise this many bars
    int minHz = kDefaultMinHz;                  // configured range, sanitized as the analyzer does;
    int maxHz = kDefaultMaxHz;                  //   filter-bank bands are picked from it
    double axisMinHz = kDefaultMinHz;           // frequency axis ends
    double axisMaxHz = kDefaultMaxHz;
    bool nyquistCap = true;                     // the axis stops at half the sample rate
    std::vector<filterbank::Band> bands;        // filter bank, Bars mode: one per bar
};

inline DisplaySettings getDisplaySettings() {
    DisplaySettings d;
    d.analysis = getAnalysis();
    d.bandFraction = getFilterBankFraction();
    d.drawMode = getConfigInt(kKeyDrawMode, kDefaultDrawMode) == DrawModeCurve ? DrawModeCurve : DrawModeBars;
    d.freqScale = (int)getConfigInt(kKeyFreqScale, kDefaultFreqScale);
    d.minHz = std::max<int>(10, (int)getConfigInt(kKeyMinHz, kDefaultMinHz));
    d.maxHz = std::max<int>(d.minHz + 100, (int)getConfigInt(kKeyMaxHz, kDefaultMaxHz));
    const int64_t bars = getConfigInt(kKeyBarCount, kDefaultBarCount);

    if (d.analysis == AnalysisFilterBank && d.drawMode == DrawModeBars) {
        // One bar per band, as many as the range holds, on a log axis that runs
        // from the first band's lower edge to the last band's upper edge, so
        // evenly spaced bars line up with the bands. Not limited to Nyquist:
        // a band above it stays in place and reads zero.
        d.bands = filterbank::bandTable(d.bandFraction, d.minHz, d.maxHz);
        d.freqScale = FreqScaleLog;
        d.fixedScale = true;
        d.autoBars = false;
        d.barCount = (int)d.bands.size();
        d.axisMinHz = d.bands.front().f1;
        d.axisMaxHz = d.bands.back().f2;
        d.nyquistCap = false;
        return d;
    }
    // Curve mode always follows the view; Bars only when set to Auto.
    d.autoBars = bars == kBarCountAuto || d.drawMode == DrawModeCurve;
    d.barCount = (int)bars;
    d.axisMinHz = d.minHz;
    d.axisMaxHz = d.maxHz;
    return d;
}

} // namespace spectrum_config
