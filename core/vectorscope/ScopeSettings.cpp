#include "vectorscope/ScopeSettings.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(vectorscope)
namespace {
int clamped(SettingsStore& store, const char* key, int fallback, int low, int high) {
    return static_cast<int>(std::clamp<std::int64_t>(store.getInt(key, fallback), low, high));
}
std::uint32_t colour(SettingsStore& store, const char* key, std::uint32_t fallback) {
    return static_cast<std::uint32_t>(store.getInt(key, fallback));
}
}

float brightnessFactor(int percent) { return 0.1f * std::pow(40.0f, static_cast<float>(percent) / 100.0f); }

ColourSet loadColours(SettingsStore& store, const ColourKeys& keys, const ColourSet& fallback) {
    ColourSet c;
    c.trace = colour(store, keys.trace, fallback.trace);
    c.background = colour(store, keys.background, fallback.background);
    c.grid = colour(store, keys.grid, fallback.grid);
    for (std::size_t b = 0; b < c.bands.size(); ++b) c.bands[b] = colour(store, keys.bands[b], fallback.bands[b]);
    return c;
}
void storeColours(SettingsStore& store, const ColourKeys& keys, const ColourSet& c) {
    store.setInt(keys.trace, c.trace);
    store.setInt(keys.background, c.background);
    store.setInt(keys.grid, c.grid);
    for (std::size_t b = 0; b < c.bands.size(); ++b) store.setInt(keys.bands[b], c.bands[b]);
}

ScopeSettings loadSettings(SettingsStore& store) {
    ScopeSettings s;
    s.lissajous = store.getInt(kKeyScopeStyle, kDefaultScopeStyle) == ScopeStyleLissajous;
    s.connect = store.getInt(kKeyDrawMode, kDefaultDrawMode) != DrawModeDots;
    s.bandTrace = store.getInt(kKeyTraceColorMode, kDefaultTraceColorMode) == TraceColorBands;
    // Anything under the smallest size the slider offers is auto.
    const int dotSize = clamped(store, kKeyDotSize, kDefaultDotSize, 0, kMaxDotSize);
    s.dotSize = dotSize < kMinDotSize ? 0.0 : dotSize / 10.0;
    s.persistence = clamped(store, kKeyPersistenceMs, kDefaultPersistenceMs, kMinPersistenceMs, kMaxPersistenceMs) / 1000.0;
    s.brightness = brightnessFactor(clamped(store, kKeyBrightness, kDefaultBrightness, 0, 100));
    s.autoGain = store.getBool(kKeyAutoGain, kDefaultAutoGain);
    s.gainDb = clamped(store, kKeyGainDb, kDefaultGainDb, 0, kMaxGainDb);
    s.showCorrelation = store.getBool(kKeyShowCorrelation, kDefaultShowCorrelation);
    s.bandMeters = store.getInt(kKeyCorrelationMode, kDefaultCorrelationMode) == CorrelationBands;
    s.meterPosition = static_cast<int>(store.getInt(kKeyMeterPosition, kDefaultMeterPosition));
    s.barThickness = clamped(store, kKeyBarThickness, kDefaultBarThickness, kMinBarThickness, kMaxBarThickness);
    s.integration = clamped(store, kKeyIntegrationMs, kDefaultIntegrationMs, kMinIntegrationMs, kMaxIntegrationMs) / 1000.0;
    s.rangeHold = clamped(store, kKeyRangeHoldMs, kDefaultRangeHoldMs, 0, kMaxRangeHoldMs) / 1000.0;
    s.lowHz = clamped(store, kKeyLowHz, kDefaultLowHz, kMinLowHz, kMaxLowHz);
    s.highHz = clamped(store, kKeyHighHz, kDefaultHighHz, kMinHighHz, kMaxHighHz);
    s.showGrid = store.getBool(kKeyShowGrid, kDefaultShowGrid);
    s.showLabels = store.getBool(kKeyShowLabels, kDefaultShowLabels);
    s.gridOpacity = clamped(store, kKeyGridOpacity, kDefaultGridOpacity, 0, 100);
    s.glass = store.getBool(kKeyGlassBackground, kDefaultGlassBackground);
    s.colours = static_cast<ColorMode>(clamped(store, kKeyColorMode, kDefaultColorMode, ColorModeSystem, ColorModeDark));
    const std::int64_t mode = store.getInt(kKeyColorMode, kDefaultColorMode);
    s.appearance = mode == ColorModeLight ? ColorModeLight : mode == ColorModeDark ? ColorModeDark : ColorModeSystem;
    s.light = loadColours(store, kKeysLight, kDefaultLight);
    s.dark = loadColours(store, kKeysDark, kDefaultDark);
    return s;
}

stereo::StereoAnalyzer::Settings analyzerSettings(const ScopeSettings& s) {
    stereo::StereoAnalyzer::Settings a;
    a.integrationSeconds = s.integration;
    a.multiband = s.showCorrelation && s.bandMeters;               // the band meters only run while their bars are on screen
    a.bandTrace = s.bandTrace;
    a.lowHz = s.lowHz;
    a.highHz = s.highHz;
    a.lissajous = s.lissajous;
    a.autoGain = s.autoGain;
    a.manualGain = static_cast<float>(std::pow(10.0, s.gainDb / 20.0));
    return a;
}
JL_COMPONENT_END
