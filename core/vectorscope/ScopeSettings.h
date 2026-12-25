//
//  ScopeSettings.h
//  core/vectorscope
//
//  What the user can set: the stored keys, their ranges and defaults, and the
//  settings that the panel works with.
//

#pragma once

#include "common/Settings.h"
#include "vectorscope/StereoAnalysis.h"
#include <array>

JL_COMPONENT_BEGIN(vectorscope)

// What the scope plots
enum ScopeStyle {
    ScopeStyleGoniometer = 0,   // Mid up, side across: mono is vertical
    ScopeStyleLissajous = 1     // Left across, right up: mono is diagonal
};

// How the trace is drawn
enum DrawMode {
    DrawModeLines = 0,      // Samples joined by lines; fast beam movement is dimmer
    DrawModeDots = 1        // One dot per sample
};

// How the trace is coloured
enum TraceColorMode {
    TraceColorSingle = 0,   // One trace colour
    TraceColorBands = 1     // Low / mid / high bands, each in its own colour
};

// Correlation meter layout
enum CorrelationMode {
    CorrelationSingle = 0,  // One broadband bar
    CorrelationBands = 1    // Low / mid / high bars
};

// Which colour pair the panel draws with: the one for foobar2000's
// appearance, or always the light or the dark one
enum ColorMode {
    ColorModeSystem = 0,
    ColorModeLight = 1,
    ColorModeDark = 2
};

// --- Defaults ---
constexpr int      kDefaultScopeStyle     = ScopeStyleGoniometer;
constexpr int      kDefaultDrawMode       = DrawModeLines;
constexpr int      kDefaultTraceColorMode = TraceColorBands;
constexpr int      kDefaultDotSize        = 0;       // Dot diameter in tenths of a point; 0 = auto
constexpr int      kMinDotSize            = 10;
constexpr int      kMaxDotSize            = 80;
constexpr int      kDefaultPersistenceMs  = 101;     // Afterglow time constant
constexpr int      kMinPersistenceMs      = 20;
constexpr int      kMaxPersistenceMs      = 2000;
constexpr int      kDefaultBrightness     = 74;      // Trace brightness 0-100
constexpr bool     kDefaultAutoGain       = true;    // Scale quiet material up to fill the scope
constexpr int      kDefaultGainDb         = 0;       // Fixed gain when auto gain is off
constexpr int      kMaxGainDb             = 36;
constexpr bool     kDefaultShowCorrelation = true;
constexpr int      kDefaultCorrelationMode = CorrelationBands;
constexpr int      kDefaultMeterPosition  = 4;       // scope_layout::MeterRight
constexpr int      kDefaultBarThickness   = 12;      // Correlation bar thickness, points
constexpr int      kMinBarThickness       = 4;
constexpr int      kMaxBarThickness       = 24;
constexpr int      kDefaultIntegrationMs  = 284;     // Correlation time window
constexpr int      kMinIntegrationMs      = 100;
constexpr int      kMaxIntegrationMs      = 3000;
constexpr int      kDefaultRangeHoldMs    = 200;     // How long the meter's recent range is held; 0 = off
constexpr int      kMaxRangeHoldMs        = 5000;
constexpr int      kDefaultLowHz          = 160;     // Low / mid crossover
constexpr int      kMinLowHz              = 40;
constexpr int      kMaxLowHz              = 1000;
constexpr int      kDefaultHighHz         = 2000;    // Mid / high crossover
constexpr int      kMinHighHz             = 1000;
constexpr int      kMaxHighHz             = 12000;
constexpr bool     kDefaultShowGrid       = true;    // Diamond, M/S axes, L/R diagonals
constexpr bool     kDefaultShowLabels     = true;    // L / R / M / S and correlation scale
constexpr int      kDefaultGridOpacity    = 32;      // Grid line opacity 0-100
constexpr bool     kDefaultGlassBackground = false;
constexpr int      kDefaultColorMode      = ColorModeSystem;

// One appearance's colours (ARGB, Display P3).
constexpr int kBandCount = 3;
struct ColourSet {
    std::uint32_t trace = 0, background = 0, grid = 0;
    std::array<std::uint32_t, kBandCount> bands{};   // low, mid, high of the band-coloured trace
    bool operator==(const ColourSet&) const = default;
};
// The P4 white theme. Red is left to the correlation meter's out-of-phase reading.
constexpr ColourSet kDefaultLight{ 0xFF3C434B, 0xFFF4F5F6, 0xFF6E767E, { 0xFFB86A00, 0xFF3C434B, 0xFF2D6CC0 } };  // Slate, off-white, gray; amber, white, blue
constexpr ColourSet kDefaultDark{ 0xFFE6EDF2, 0xFF0F1113, 0xFFD5DCE2, { 0xFFFFB000, 0xFFE6EDF2, 0xFF6FB7FF } };   // P4 phosphor white, near-black, pale gray

// --- Stored keys ---
inline constexpr const char* kKeyScopeStyle       = "foo_jl_vectorscope.scope_style";
inline constexpr const char* kKeyDrawMode         = "foo_jl_vectorscope.draw_mode";
inline constexpr const char* kKeyTraceColorMode   = "foo_jl_vectorscope.trace_color_mode";
inline constexpr const char* kKeyDotSize          = "foo_jl_vectorscope.dot_size";
inline constexpr const char* kKeyPersistenceMs    = "foo_jl_vectorscope.persistence_ms";
inline constexpr const char* kKeyBrightness       = "foo_jl_vectorscope.brightness";
inline constexpr const char* kKeyAutoGain         = "foo_jl_vectorscope.auto_gain";
inline constexpr const char* kKeyGainDb           = "foo_jl_vectorscope.gain_db";
inline constexpr const char* kKeyShowCorrelation  = "foo_jl_vectorscope.show_correlation";
inline constexpr const char* kKeyCorrelationMode  = "foo_jl_vectorscope.correlation_mode";
inline constexpr const char* kKeyMeterPosition    = "foo_jl_vectorscope.correlation_position";
inline constexpr const char* kKeyBarThickness     = "foo_jl_vectorscope.correlation_bar_thickness";
inline constexpr const char* kKeyIntegrationMs    = "foo_jl_vectorscope.integration_ms";
inline constexpr const char* kKeyRangeHoldMs      = "foo_jl_vectorscope.correlation_range_hold_ms";
inline constexpr const char* kKeyLowHz            = "foo_jl_vectorscope.xover_low_hz";
inline constexpr const char* kKeyHighHz           = "foo_jl_vectorscope.xover_high_hz";
inline constexpr const char* kKeyShowGrid         = "foo_jl_vectorscope.show_grid";
inline constexpr const char* kKeyShowLabels       = "foo_jl_vectorscope.show_labels";
inline constexpr const char* kKeyGridOpacity      = "foo_jl_vectorscope.grid_opacity";
inline constexpr const char* kKeyGlassBackground  = "foo_jl_vectorscope.glass_background";
inline constexpr const char* kKeyColorMode        = "foo_jl_vectorscope.color_mode";    // ColorMode: which colour pair is drawn
struct ColourKeys { const char *trace, *background, *grid; std::array<const char*, kBandCount> bands; };
inline constexpr ColourKeys kKeysLight{ "foo_jl_vectorscope.trace_color_light", "foo_jl_vectorscope.bg_color_light", "foo_jl_vectorscope.grid_color_light",
    { "foo_jl_vectorscope.band_low_color_light", "foo_jl_vectorscope.band_mid_color_light", "foo_jl_vectorscope.band_high_color_light" } };
inline constexpr ColourKeys kKeysDark{ "foo_jl_vectorscope.trace_color_dark", "foo_jl_vectorscope.bg_color_dark", "foo_jl_vectorscope.grid_color_dark",
    { "foo_jl_vectorscope.band_low_color_dark", "foo_jl_vectorscope.band_mid_color_dark", "foo_jl_vectorscope.band_high_color_dark" } };

// 0-100 slider -> 0.1x .. 4x, exponential so each step looks even.
float brightnessFactor(int percent);

// The settings as the panel uses them. By default those of an empty store.
struct ScopeSettings {
    bool lissajous = kDefaultScopeStyle == ScopeStyleLissajous;    // square L/R picture instead of the M/S diamond
    bool connect = kDefaultDrawMode != DrawModeDots;               // samples joined by lines
    bool bandTrace = kDefaultTraceColorMode == TraceColorBands;    // trace coloured by band
    double dotSize = kDefaultDotSize / 10.0;                       // points; 0 = auto
    double persistence = kDefaultPersistenceMs / 1000.0;           // seconds
    float brightness = brightnessFactor(kDefaultBrightness);       // energy multiplier
    bool autoGain = kDefaultAutoGain;
    int gainDb = kDefaultGainDb;
    bool showCorrelation = kDefaultShowCorrelation;
    bool bandMeters = kDefaultCorrelationMode == CorrelationBands;
    int meterPosition = kDefaultMeterPosition;                     // scope_layout::MeterPosition, or a number it doesn't know
    int barThickness = kDefaultBarThickness;                       // points
    double integration = kDefaultIntegrationMs / 1000.0;           // seconds
    double rangeHold = kDefaultRangeHoldMs / 1000.0;               // seconds; 0 = off
    int lowHz = kDefaultLowHz, highHz = kDefaultHighHz;
    bool showGrid = kDefaultShowGrid, showLabels = kDefaultShowLabels;
    int gridOpacity = kDefaultGridOpacity;
    bool glass = kDefaultGlassBackground;
    // Two readings of one key. A number above 2 draws the dark colours, but leaves the panel's appearance to the system.
    ColorMode colours = static_cast<ColorMode>(kDefaultColorMode);
    ColorMode appearance = static_cast<ColorMode>(kDefaultColorMode);
    ColourSet light = kDefaultLight, dark = kDefaultDark;

    // Whether the dark pair is drawn, and the pair itself. hostDark: foobar2000's appearance, not the panel's own.
    bool usesDark(bool hostDark) const { return colours == ColorModeDark || (colours != ColorModeLight && hostDark); }
    const ColourSet& drawn(bool hostDark) const { return usesDark(hostDark) ? dark : light; }
    // The appearance of the panel itself, for the system's own colours (the meter's red) and the glass. For a number above 2
    // it isn't always that of the drawn pair.
    bool appearsDark(bool hostDark) const { return appearance == ColorModeDark || (appearance != ColorModeLight && hostDark); }

    bool operator==(const ScopeSettings&) const = default;
};

// Stored values are user-editable: ranges are kept, and nothing is written back.
ScopeSettings loadSettings(SettingsStore& store);
ColourSet loadColours(SettingsStore& store, const ColourKeys& keys, const ColourSet& fallback);
void storeColours(SettingsStore& store, const ColourKeys& keys, const ColourSet& colours);

stereo::StereoAnalyzer::Settings analyzerSettings(const ScopeSettings& settings);

JL_COMPONENT_END
