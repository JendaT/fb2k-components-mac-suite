//
//  ScopeSettings.h
//  core/vectorscope
//
//  Configuration enums, defaults and keys.
//

#pragma once

#include "common/Base.h"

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

// Default colors (ARGB): the P4 white theme
constexpr std::uint32_t kDefaultTraceColorLight = 0xFF3C434B;  // Slate
constexpr std::uint32_t kDefaultBgColorLight    = 0xFFF4F5F6;  // Off-white
constexpr std::uint32_t kDefaultGridColorLight  = 0xFF6E767E;  // Gray
constexpr std::uint32_t kDefaultTraceColorDark  = 0xFFE6EDF2;  // P4 phosphor white
constexpr std::uint32_t kDefaultBgColorDark     = 0xFF0F1113;  // Near-black
constexpr std::uint32_t kDefaultGridColorDark   = 0xFFD5DCE2;  // Pale gray

// Band colours for the band-coloured trace: low, mid, high (the P4 white
// theme's). Red is left to the correlation meter's out-of-phase reading.
constexpr int      kBandCount = 3;
constexpr std::uint32_t kDefaultBandColorLight[kBandCount] = { 0xFFB86A00, 0xFF3C434B, 0xFF2D6CC0 };  // Amber, white, blue
constexpr std::uint32_t kDefaultBandColorDark[kBandCount]  = { 0xFFFFB000, 0xFFE6EDF2, 0xFF6FB7FF };

// --- Config keys (stored under kConfigPrefix) ---
static const char* const kConfigPrefix        = "foo_jl_vectorscope.";
static const char* const kKeyScopeStyle       = "scope_style";
static const char* const kKeyDrawMode         = "draw_mode";
static const char* const kKeyTraceColorMode   = "trace_color_mode";
static const char* const kKeyDotSize          = "dot_size";
static const char* const kKeyPersistenceMs    = "persistence_ms";
static const char* const kKeyBrightness       = "brightness";
static const char* const kKeyAutoGain         = "auto_gain";
static const char* const kKeyGainDb           = "gain_db";
static const char* const kKeyShowCorrelation  = "show_correlation";
static const char* const kKeyCorrelationMode  = "correlation_mode";
static const char* const kKeyMeterPosition    = "correlation_position";
static const char* const kKeyBarThickness     = "correlation_bar_thickness";
static const char* const kKeyIntegrationMs    = "integration_ms";
static const char* const kKeyRangeHoldMs      = "correlation_range_hold_ms";
static const char* const kKeyLowHz            = "xover_low_hz";
static const char* const kKeyHighHz           = "xover_high_hz";
static const char* const kKeyShowGrid         = "show_grid";
static const char* const kKeyShowLabels       = "show_labels";
static const char* const kKeyGridOpacity      = "grid_opacity";
static const char* const kKeyGlassBackground  = "glass_background";
static const char* const kKeyColorMode        = "color_mode";    // ColorMode: which colour pair is drawn
static const char* const kKeyTraceColorLight  = "trace_color_light";
static const char* const kKeyBgColorLight     = "bg_color_light";
static const char* const kKeyGridColorLight   = "grid_color_light";
static const char* const kKeyTraceColorDark   = "trace_color_dark";
static const char* const kKeyBgColorDark      = "bg_color_dark";
static const char* const kKeyGridColorDark    = "grid_color_dark";
static const char* const kKeyBandColorLight[kBandCount] = { "band_low_color_light", "band_mid_color_light", "band_high_color_light" };
static const char* const kKeyBandColorDark[kBandCount]  = { "band_low_color_dark", "band_mid_color_dark", "band_high_color_dark" };

JL_COMPONENT_END
