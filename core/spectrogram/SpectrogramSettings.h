//
//  SpectrogramSettings.h
//
//  The stored settings: keys, enums, defaults, and what the picture and its
//  frame read from them. All are integers; the enums' numbers are stored, so
//  they never change.
//

#pragma once

#include "common/Settings.h"
#include "spectrogram/SpectrogramColormaps.h"
#include "spectrogram/SpectrogramEngine.h"
#include <cstdint>

JL_COMPONENT_BEGIN(spectrogram)
namespace config {

// Which signal is analysed (downmixed from the first two channels)
enum Channel {
    ChannelMid = 0,         // (L + R) / 2
    ChannelLeft = 1,
    ChannelRight = 2,
    ChannelSide = 3         // (L - R) / 2
};

// Which way the frequency axis runs, as in the Spectrum Analyzer: the same
// setting on both panels lines up their frequency axes.
enum Orientation {
    OrientationHorizontal = 0,  // Frequency along X, time flows vertically
    OrientationVertical = 1     // Frequency along Y, time flows sideways
};

// --- Defaults ---
// Enum-valued settings (analysis mode, frequency scale, window) store the
// SpectrogramEngine enum values directly.
inline constexpr int      kDefaultFftSize     = 4096;   // Base FFT window at 44.1/48 kHz (power of 2)
inline constexpr int      kDefaultAnalysisMode = 2;     // Reassigned: thin bass lines without time smear
inline constexpr int      kDefaultWindow      = 0;      // Hann
inline constexpr int      kDefaultChannel     = ChannelMid;
inline constexpr int      kDefaultFreqScale   = 0;      // Logarithmic
inline constexpr int      kDefaultMinHz       = 20;     // Lowest displayed frequency
inline constexpr int      kDefaultMaxHz       = 20000;  // Highest displayed frequency
inline constexpr int      kDefaultTopDb       = 0;      // Level mapped to the brightest color (dBFS)
inline constexpr int      kDefaultRangeDb     = 60;     // dB span below the top level
inline constexpr int      kDefaultSlopeTenths = 0;      // Tilt around 1 kHz, tenths of dB per octave
inline constexpr int      kDefaultColormap    = 0;      // Index into colormap::kMaps, or kCustomMap
inline constexpr int      kDefaultScrollSpeed = 120;    // Points per second
inline constexpr int      kDefaultOrientation = OrientationVertical;
inline constexpr bool     kDefaultReverseScroll = false; // New audio at the left (vertical) or bottom (horizontal)
// Orientation of the full-screen view, independent of the panel's:
// kFullScreenSameAsPanel, or an Orientation value.
inline constexpr int      kFullScreenSameAsPanel = -1;
inline constexpr int      kDefaultFullScreenOrientation = kFullScreenSameAsPanel;
inline constexpr bool     kDefaultShowFreqAxis = true;  // Frequency labels right of the plot
inline constexpr bool     kDefaultShowLegend  = true;   // Color/dB scale on the right edge
inline constexpr int      kDefaultGridOpacity = 15;     // Frequency gridline opacity 0-100 (0 hides)
inline constexpr int      kDefaultFreqFontSize = 11;    // Frequency label size, points
inline constexpr int      kDefaultDbFontSize  = 11;     // dB scale label size, points
inline constexpr int      kMinFontSize        = 8;
inline constexpr int      kMaxFontSize        = 16;

// Panel colors (ARGB): margins around the plot, and gridlines. Labels are
// derived from the background so they stay readable on any of them.
inline constexpr uint32_t kDefaultBgColorLight   = 0xFFF2F2F2;
inline constexpr uint32_t kDefaultBgColorDark    = 0xFF161616;
inline constexpr uint32_t kDefaultGridColorLight = 0xFF808080;
inline constexpr uint32_t kDefaultGridColorDark  = 0xFF909090;

// Which pair the panel draws with: the one for foobar2000's appearance, or
// always the light or the dark one
enum ColorMode { ColorModeSystem = 0, ColorModeLight = 1, ColorModeDark = 2 };
inline constexpr int      kDefaultColorMode = ColorModeSystem;

// --- Keys, as they are stored ---
inline constexpr const char* kKeyFftSize        = "foo_jl_spectrogram.fft_size";
inline constexpr const char* kKeyAnalysisMode   = "foo_jl_spectrogram.analysis_mode";
inline constexpr const char* kKeyWindow         = "foo_jl_spectrogram.window";
inline constexpr const char* kKeyChannel        = "foo_jl_spectrogram.channel";
inline constexpr const char* kKeyFreqScale      = "foo_jl_spectrogram.freq_scale";
inline constexpr const char* kKeyMinHz          = "foo_jl_spectrogram.min_hz";
inline constexpr const char* kKeyMaxHz          = "foo_jl_spectrogram.max_hz";
inline constexpr const char* kKeyTopDb          = "foo_jl_spectrogram.top_db";
inline constexpr const char* kKeyRangeDb        = "foo_jl_spectrogram.range_db";
inline constexpr const char* kKeySlopeTenths    = "foo_jl_spectrogram.slope_tenths";
inline constexpr const char* kKeyColormap       = "foo_jl_spectrogram.colormap";
inline constexpr const char* kKeyScrollSpeed    = "foo_jl_spectrogram.scroll_speed";
inline constexpr const char* kKeyOrientation    = "foo_jl_spectrogram.orientation";
inline constexpr const char* kKeyReverseScroll  = "foo_jl_spectrogram.reverse_scroll";
inline constexpr const char* kKeyFullScreenOrientation = "foo_jl_spectrogram.full_screen_orientation";
inline constexpr const char* kKeyShowFreqAxis   = "foo_jl_spectrogram.show_freq_axis";
inline constexpr const char* kKeyShowLegend     = "foo_jl_spectrogram.show_legend";
inline constexpr const char* kKeyGridOpacity    = "foo_jl_spectrogram.grid_opacity";
inline constexpr const char* kKeyFreqFontSize   = "foo_jl_spectrogram.freq_font_size";
inline constexpr const char* kKeyDbFontSize     = "foo_jl_spectrogram.db_font_size";
inline constexpr const char* kKeyBgColorLight   = "foo_jl_spectrogram.bg_color_light";
inline constexpr const char* kKeyBgColorDark    = "foo_jl_spectrogram.bg_color_dark";
inline constexpr const char* kKeyGridColorLight = "foo_jl_spectrogram.grid_color_light";
inline constexpr const char* kKeyGridColorDark  = "foo_jl_spectrogram.grid_color_dark";
inline constexpr const char* kKeyColorMode      = "foo_jl_spectrogram.color_mode";   // ColorMode
// Custom colormap: floor, low, mid, peak (see colormap::kCustomStops)
inline constexpr const char* kKeyCustomColors[] = {
    "foo_jl_spectrogram.custom_color_floor", "foo_jl_spectrogram.custom_color_low",
    "foo_jl_spectrogram.custom_color_mid", "foo_jl_spectrogram.custom_color_peak"
};

// --- What is read together ---

// For the columns.
struct Analysis {
    SpectrogramEngine::Settings engine;
    int channel = kDefaultChannel;
    int scrollSpeed = kDefaultScrollSpeed;   // 10-480 points per second
};
Analysis readAnalysis(SettingsStore& store);

// For the view.
struct Display {
    bool     horizontal = false;    // frequency along X, time flows vertically
    bool     reverse = false;       // newest column at the left / bottom edge
    int      scale = -1;            // -1: nothing read yet
    int      minHz = 0;
    int      maxHz = 0;             // at least 100 above minHz
    int      topDb = 0;
    int      rangeDb = 0;           // at least 10
    int      colormap = 0;
    int      gridOpacity = 0;
    bool     showFreqAxis = false;
    bool     showLegend = false;
    double   freqFontSize = 0.0;
    double   dbFontSize = 0.0;
    uint32_t bgColorLight = 0;
    uint32_t bgColorDark = 0;
    uint32_t gridColorLight = 0;
    uint32_t gridColorDark = 0;
    int      colorMode = 0;         // ColorMode

    // Whether a picture drawn under these settings would sit at the wrong
    // place against the axis of the others.
    bool misplacedIn(const Display& next) const;
};
Display readDisplay(SettingsStore& store, bool fullScreen);

} // namespace config
JL_COMPONENT_END
