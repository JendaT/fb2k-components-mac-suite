//
//  LevelMeterConfig.h
//  core/levelmeter
//
//  Configuration keys, defaults and accessors, plus the loaders that turn
//  stored settings into the engine's and renderer's structs. Every value is
//  stored as an integer.
//

#pragma once

#include "common/Settings.h"
#include "levelmeter/DisplaySettings.h"
#include "levelmeter/LevelMeterThemes.h"
#include "levelmeter/MeterEngine.h"
#include <algorithm>
#include <cstdint>
#include <string>

JL_COMPONENT_BEGIN(levelmeter)

// Which colour set the meter draws: the one for foobar2000's appearance, or
// always the light or the dark one
enum ColorMode {
    ColorModeSystem = 0,
    ColorModeLight = 1,
    ColorModeDark = 2
};

// --- Ranges and defaults ---
constexpr int kDefaultStyle          = (int)MeterStyle::Digital;
constexpr int kDefaultOrientation    = (int)Orientation::Auto;
constexpr int kDefaultBarMode        = (int)BarMode::PeakAndRms;
constexpr int kDefaultScale          = (int)ScaleType::Dbfs;
constexpr int kDefaultSpacing        = (int)ScaleSpacing::Extended;
constexpr int kDefaultFloorDb        = -60;
inline constexpr int kFloorChoices[]     = { -24, -40, -48, -60, -72, -80, -90, -120 };
constexpr bool kDefaultSegments      = false;
constexpr int kDefaultTextSize       = 10;   // readout size, pt; the rest of the text scales with it
inline constexpr int kTextSizes[]        = { 9, 10, 12, 14 };
constexpr bool kDefaultShowReadouts  = true;
constexpr bool kDefaultShowLoudness  = true;
constexpr bool kDefaultShowCorrelation = true;
constexpr bool kDefaultShowBalance   = true;
constexpr bool kDefaultTruePeak      = true;
constexpr int kDefaultWarnDb         = -12;
constexpr int kDefaultOverDb         = -3;
constexpr int kMinZoneDb             = -40;
constexpr int kDefaultRmsMs          = 300;
constexpr int kMinRmsMs              = 50;
constexpr int kMaxRmsMs              = 3000;
constexpr bool kDefaultRmsSinePeak   = false;
constexpr int kDefaultPeakFallTenths = 118;   // 20 dB in 1.7 s
constexpr int kMinPeakFallTenths     = 30;
constexpr int kMaxPeakFallTenths     = 600;
constexpr int kDefaultPeakHoldMs     = 1500;
constexpr int kMaxPeakHoldMs         = 5000;
constexpr bool kDefaultHoldForever   = false;
// Clip light after this many samples in a row at full scale; 1 is any peak.
// 3 is a real clip: mastered music often touches full scale for one sample.
constexpr int kDefaultOverSamples    = 3;
inline constexpr int kOverSampleChoices[] = { 1, 2, 3, 4, 5, 8, 10 };
constexpr int kDefaultTargetLufs     = -14;
inline constexpr int kTargetChoices[]    = { -9, -11, -14, -16, -18, -23, -24 };
constexpr bool kDefaultResetOnTrack  = true;
constexpr bool kDefaultResetPeaksOnTrack = true;
constexpr int kDefaultFace           = (int)FaceStyle::Vintage;
constexpr int kDefaultNeedleLayout   = (int)NeedleLayout::Auto;
constexpr int kDefaultNeedle         = (int)NeedleBallistics::VU;
constexpr int kDefaultReferenceDb    = -18;
constexpr int kMinReferenceDb        = -24;
constexpr int kMaxReferenceDb        = -6;
constexpr bool kDefaultPeakLed       = true;
constexpr int kDefaultPeakLedDb      = -1;
constexpr int kMinPeakLedDb          = -20;
constexpr bool kDefaultGlass         = false;
constexpr int kDefaultColorMode      = ColorModeSystem;

// --- Config keys (stored under kConfigPrefix) ---
inline constexpr const char* kConfigPrefix      = "foo_jl_levelmeter.";
inline constexpr const char* kKeyStyle          = "style";
inline constexpr const char* kKeyOrientation    = "orientation";
inline constexpr const char* kKeyBarMode        = "bar_mode";
inline constexpr const char* kKeyScale          = "scale";
inline constexpr const char* kKeySpacing        = "scale_spacing";
inline constexpr const char* kKeyFloorDb        = "floor_db";
inline constexpr const char* kKeySegments       = "segments";
inline constexpr const char* kKeyTextSize       = "text_size";
inline constexpr const char* kKeyShowReadouts   = "show_readouts";
inline constexpr const char* kKeyShowLoudness   = "show_loudness";
inline constexpr const char* kKeyShowCorrelation = "show_correlation";
inline constexpr const char* kKeyShowBalance    = "show_balance";
// Before correlation and balance had their own switches; seeds both.
inline constexpr const char* kKeyShowStereoLegacy = "show_stereo";
inline constexpr const char* kKeyTruePeak       = "true_peak";
inline constexpr const char* kKeyWarnDb         = "warn_db";
inline constexpr const char* kKeyOverDb         = "over_db";
inline constexpr const char* kKeyRmsMs          = "rms_ms";
inline constexpr const char* kKeyRmsSinePeak    = "rms_sine_reads_peak";
inline constexpr const char* kKeyPeakFallTenths = "peak_fall_tenths";
inline constexpr const char* kKeyPeakHoldMs     = "peak_hold_ms";
inline constexpr const char* kKeyHoldForever    = "peak_hold_forever";
inline constexpr const char* kKeyOverSamples    = "over_samples";
inline constexpr const char* kKeyTargetLufs     = "target_lufs";
inline constexpr const char* kKeyResetOnTrack   = "reset_loudness_on_track";
inline constexpr const char* kKeyResetPeaksOnTrack = "reset_peaks_on_track";
inline constexpr const char* kKeyFace           = "face";
inline constexpr const char* kKeyNeedleLayout   = "needle_layout";
inline constexpr const char* kKeyNeedle         = "needle_ballistics";
inline constexpr const char* kKeyReferenceDb    = "reference_db";
inline constexpr const char* kKeyPeakLed        = "peak_led";
inline constexpr const char* kKeyPeakLedDb      = "peak_led_db";
inline constexpr const char* kKeyGlass          = "glass_background";
inline constexpr const char* kKeyTheme          = "theme";
inline constexpr const char* kKeyColorMode      = "color_mode";   // ColorMode: which colour set is drawn
// Colours: background, text, safe, warn, over, loudness
constexpr int kColorCount = 6;
inline constexpr const char* kKeyColorLight[kColorCount] = {
    "bg_color_light", "text_color_light", "safe_color_light", "warn_color_light", "over_color_light", "loudness_color_light" };
inline constexpr const char* kKeyColorDark[kColorCount] = {
    "bg_color_dark", "text_color_dark", "safe_color_dark", "warn_color_dark", "over_color_dark", "loudness_color_dark" };
inline constexpr const char* kColorNames[kColorCount] = { "Background", "Text", "Level", "Warning", "Over", "Loudness" };

// --- Accessors ---
inline std::string settingKey(const char* key) { return std::string(kConfigPrefix) + key; }

inline int64_t getConfigInt(SettingsStore& store, const char* key, int64_t defaultVal) {
    return store.getInt(settingKey(key), defaultVal);
}

inline void setConfigInt(SettingsStore& store, const char* key, int64_t value) {
    store.setInt(settingKey(key), value);
}

inline bool getConfigBool(SettingsStore& store, const char* key, bool defaultVal) {
    return getConfigInt(store, key, defaultVal ? 1 : 0) != 0;
}

inline void setConfigBool(SettingsStore& store, const char* key, bool value) {
    setConfigInt(store, key, value ? 1 : 0);
}

// Stored values are user-editable; keep them inside the range the controls offer.
inline int getConfigIntClamped(SettingsStore& store, const char* key, int defaultVal, int lo, int hi) {
    const int64_t v = getConfigInt(store, key, defaultVal);
    return (int)(v < lo ? lo : (v > hi ? hi : v));
}

inline uint32_t defaultColor(int index, bool dark) {
    const MeterTheme &t = kMeterThemes[kDefaultMeterTheme];
    return dark ? t.dark[index] : t.light[index];
}

inline uint32_t getColor(SettingsStore& store, int index, bool dark) {
    return (uint32_t)getConfigInt(store, dark ? kKeyColorDark[index] : kKeyColorLight[index], defaultColor(index, dark));
}

// Write a preset's colours into config. No-op for index 0 (Custom) or invalid.
inline void applyThemeToConfig(SettingsStore& store, int index) {
    if (index <= 0 || index >= kMeterThemeCount) return;
    const MeterTheme &t = kMeterThemes[index];
    for (int i = 0; i < kColorCount; ++i) {
        setConfigInt(store, kKeyColorLight[i], t.light[i]);
        setConfigInt(store, kKeyColorDark[i], t.dark[i]);
    }
}

// One of kTextSizes; anything else stored reads as the default.
inline int getTextSize(SettingsStore& store) {
    const int64_t v = getConfigInt(store, kKeyTextSize, kDefaultTextSize);
    for (int size : kTextSizes) if (size == v) return size;
    return kDefaultTextSize;
}

// One of kOverSampleChoices; anything else stored reads as the default.
inline int getOverSamples(SettingsStore& store) {
    const int64_t v = getConfigInt(store, kKeyOverSamples, kDefaultOverSamples);
    for (int n : kOverSampleChoices) if (n == v) return n;
    return kDefaultOverSamples;
}

inline int getColorMode(SettingsStore& store) {
    return getConfigIntClamped(store, kKeyColorMode, kDefaultColorMode, ColorModeSystem, ColorModeDark);
}

inline bool getShowCorrelation(SettingsStore& store) {
    return getConfigBool(store, kKeyShowCorrelation, getConfigBool(store, kKeyShowStereoLegacy, kDefaultShowCorrelation));
}

inline bool getShowBalance(SettingsStore& store) {
    return getConfigBool(store, kKeyShowBalance, getConfigBool(store, kKeyShowStereoLegacy, kDefaultShowBalance));
}

// --- Loaders ---

inline EngineSettings loadEngineSettings(SettingsStore& store) {
    EngineSettings s;
    s.rmsWindowSeconds = getConfigIntClamped(store, kKeyRmsMs, kDefaultRmsMs, kMinRmsMs, kMaxRmsMs) / 1000.0;
    s.rmsSineReadsPeak = getConfigBool(store, kKeyRmsSinePeak, kDefaultRmsSinePeak);
    s.peakFallDbPerSecond = getConfigIntClamped(store, kKeyPeakFallTenths, kDefaultPeakFallTenths,
                                                kMinPeakFallTenths, kMaxPeakFallTenths) / 10.0;
    s.peakHoldSeconds = getConfigIntClamped(store, kKeyPeakHoldMs, kDefaultPeakHoldMs, 0, kMaxPeakHoldMs) / 1000.0;
    s.peakHoldForever = getConfigBool(store, kKeyHoldForever, kDefaultHoldForever);
    s.truePeak = getConfigBool(store, kKeyTruePeak, kDefaultTruePeak);
    s.overSamples = getOverSamples(store);
    s.needle = (NeedleBallistics)getConfigIntClamped(store, kKeyNeedle, kDefaultNeedle, 0, kNeedleBallisticsCount - 1);
    s.referenceDbfs = getConfigIntClamped(store, kKeyReferenceDb, kDefaultReferenceDb, kMinReferenceDb, kMaxReferenceDb);
    return s;
}

inline DisplaySettings loadDisplaySettings(SettingsStore& store, bool dark) {
    DisplaySettings d;
    d.style = (MeterStyle)getConfigIntClamped(store, kKeyStyle, kDefaultStyle, 0, 1);
    d.orientation = (Orientation)getConfigIntClamped(store, kKeyOrientation, kDefaultOrientation, 0, 2);
    d.barMode = (BarMode)getConfigIntClamped(store, kKeyBarMode, kDefaultBarMode, 0, 2);
    d.scale = (ScaleType)getConfigIntClamped(store, kKeyScale, kDefaultScale, 0, 3);
    d.spacing = (ScaleSpacing)getConfigIntClamped(store, kKeySpacing, kDefaultSpacing, 0, 1);
    d.floorDb = getConfigIntClamped(store, kKeyFloorDb, kDefaultFloorDb, -120, -24);
    d.segments = getConfigBool(store, kKeySegments, kDefaultSegments);
    d.textScale = getTextSize(store) / 10.0;
    d.showReadouts = getConfigBool(store, kKeyShowReadouts, kDefaultShowReadouts);
    d.showLoudness = getConfigBool(store, kKeyShowLoudness, kDefaultShowLoudness);
    d.showCorrelation = getShowCorrelation(store);
    d.showBalance = getShowBalance(store);
    d.truePeak = getConfigBool(store, kKeyTruePeak, kDefaultTruePeak);
    d.loudnessTarget = getConfigIntClamped(store, kKeyTargetLufs, kDefaultTargetLufs, -40, 0);
    d.warnDb = getConfigIntClamped(store, kKeyWarnDb, kDefaultWarnDb, kMinZoneDb, 0);
    d.overDb = std::max(d.warnDb, (double)getConfigIntClamped(store, kKeyOverDb, kDefaultOverDb, kMinZoneDb, 0));
    d.face = (FaceStyle)getConfigIntClamped(store, kKeyFace, kDefaultFace, 0, 2);
    d.needleLayout = (NeedleLayout)getConfigIntClamped(store, kKeyNeedleLayout, kDefaultNeedleLayout, 0, 2);
    d.needle = (NeedleBallistics)getConfigIntClamped(store, kKeyNeedle, kDefaultNeedle, 0, kNeedleBallisticsCount - 1);
    d.referenceDbfs = getConfigIntClamped(store, kKeyReferenceDb, kDefaultReferenceDb, kMinReferenceDb, kMaxReferenceDb);
    d.peakLed = getConfigBool(store, kKeyPeakLed, kDefaultPeakLed);
    d.peakLedDbfs = getConfigIntClamped(store, kKeyPeakLedDb, kDefaultPeakLedDb, kMinPeakLedDb, 0);

    Palette &p = d.palette;
    p.dark = dark;
    p.background = getColor(store, 0, dark);
    p.text = getColor(store, 1, dark);
    p.safe = getColor(store, 2, dark);
    p.warn = getColor(store, 3, dark);
    p.over = getColor(store, 4, dark);
    p.loudness = getColor(store, 5, dark);
    if (getConfigBool(store, kKeyGlass, kDefaultGlass)) p.background = 0;   // let the blur show through
    return d;
}

JL_COMPONENT_END
