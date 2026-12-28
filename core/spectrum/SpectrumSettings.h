//
//  SpectrumSettings.h
//
//  The settings: keys, enums, limits and defaults, the frequency scales, and
//  what the panel makes of the stored values.
//

#pragma once

#include <cmath>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>
#include "common/Settings.h"
#include "spectrum/FilterBank.h"

JL_COMPONENT_BEGIN(spectrum)

// --- Stored keys ---
inline constexpr const char* kKeyBarCount = "foo_jl_spectrum.bar_count";
inline constexpr const char* kKeyFftSize = "foo_jl_spectrum.fft_size";
inline constexpr const char* kKeyBarStyle = "foo_jl_spectrum.bar_style";
inline constexpr const char* kKeyFreqScale = "foo_jl_spectrum.freq_scale";
inline constexpr const char* kKeyDrawMode = "foo_jl_spectrum.draw_mode";
inline constexpr const char* kKeyCurveStyle = "foo_jl_spectrum.curve_style";
inline constexpr const char* kKeyColorBarBrightness = "foo_jl_spectrum.color_bar_brightness";
inline constexpr const char* kKeyOrientation = "foo_jl_spectrum.orientation";
inline constexpr const char* kKeyStereoMode = "foo_jl_spectrum.stereo_mode";
inline constexpr const char* kKeyWindow = "foo_jl_spectrum.window";
inline constexpr const char* kKeyCurveOctaveFraction = "foo_jl_spectrum.curve_octave_fraction";
inline constexpr const char* kKeyAnalysis = "foo_jl_spectrum.analysis";   // Analysis
inline constexpr const char* kKeyFilterBankFraction = "foo_jl_spectrum.filter_bank_fraction";   // bands per octave
inline constexpr const char* kKeyMinHz = "foo_jl_spectrum.min_hz";
inline constexpr const char* kKeyMaxHz = "foo_jl_spectrum.max_hz";
inline constexpr const char* kKeyGapPercent = "foo_jl_spectrum.gap_percent";
inline constexpr const char* kKeySmoothing = "foo_jl_spectrum.smoothing";
inline constexpr const char* kKeySmoothingMode = "foo_jl_spectrum.smoothing_mode";
inline constexpr const char* kKeyRmsMs = "foo_jl_spectrum.rms_ms";
inline constexpr const char* kKeyReleaseDbPerSec = "foo_jl_spectrum.release_db_s";
inline constexpr const char* kKeySlopeTenths = "foo_jl_spectrum.slope_tenths";
inline constexpr const char* kKeyShadowFallSpeed = "foo_jl_spectrum.shadow_fall_speed";
inline constexpr const char* kKeyPeakFallSpeed = "foo_jl_spectrum.peak_fall_speed";   // up to 0.3.0: 0-100 gravity, read only to migrate
inline constexpr const char* kKeyPeakFallDbPerSec = "foo_jl_spectrum.peak_fall_db_s";
inline constexpr const char* kKeyPeakHoldMs = "foo_jl_spectrum.peak_hold_ms";
inline constexpr const char* kKeyPeakHold = "foo_jl_spectrum.peak_hold";
inline constexpr const char* kKeyPeakHoldForever = "foo_jl_spectrum.peak_hold_forever";
inline constexpr const char* kKeyTopDb = "foo_jl_spectrum.top_db";
inline constexpr const char* kKeyRangeDb = "foo_jl_spectrum.range_db";
inline constexpr const char* kKeyShowDbGuides = "foo_jl_spectrum.show_db_guides";
inline constexpr const char* kKeyShowFreqAxis = "foo_jl_spectrum.show_freq_axis";
inline constexpr const char* kKeyShowLegend = "foo_jl_spectrum.show_legend";
inline constexpr const char* kKeyShadowFill = "foo_jl_spectrum.shadow_fill";
inline constexpr const char* kKeyLedSegments = "foo_jl_spectrum.led_segments";
inline constexpr const char* kKeyLedGlowMs = "foo_jl_spectrum.led_glow_ms";
inline constexpr const char* kKeyGridOpacity = "foo_jl_spectrum.grid_opacity";
inline constexpr const char* kKeyGridColorLight = "foo_jl_spectrum.grid_color_light";
inline constexpr const char* kKeyGridColorDark = "foo_jl_spectrum.grid_color_dark";
inline constexpr const char* kKeyTheme = "foo_jl_spectrum.color_theme";
inline constexpr const char* kKeyGlassBackground = "foo_jl_spectrum.glass_background";
inline constexpr const char* kKeyColorMode = "foo_jl_spectrum.color_mode";   // ColorMode: which colour pair is drawn
inline constexpr const char* kKeyBarColorLight = "foo_jl_spectrum.bar_color_light";
inline constexpr const char* kKeyBgColorLight = "foo_jl_spectrum.bg_color_light";
inline constexpr const char* kKeyBarColorDark = "foo_jl_spectrum.bar_color_dark";
inline constexpr const char* kKeyBgColorDark = "foo_jl_spectrum.bg_color_dark";

// Bar fill styles
enum BarStyle {
    BarStyleSolid = 0,      // Single color
    BarStyleGradient = 1,   // Vertical gradient (bottom -> top)
    BarStyleSpectrum = 2    // Hue mapped across frequency (low -> high)
};

// Frequency axis mapping
enum FreqScale {
    FreqScaleLog = 0,       // Logarithmic (musically natural)
    FreqScaleLinear = 1,    // Linear
    FreqScaleSoftLog = 2    // log10(1 + f/50): log highs, near-linear lows
};

// Corner of the soft-log scale: below it the axis runs close to linear, so the
// bottom octaves take far less width than on a pure log axis.
constexpr double kSoftLogCornerHz = 50.0;

// Axis position of a frequency in scale units. A frequency's fraction across
// the plot is (pos(f) - pos(min)) / (pos(max) - pos(min)); the analyzer's band
// table and the view's gridlines both go through this so they stay aligned.
inline double freqScalePos(int scale, double hz) {
    switch (scale) {
        case FreqScaleLinear:  return hz;
        case FreqScaleSoftLog: return std::log10(1.0 + hz / kSoftLogCornerHz);
        default:               return std::log10(hz);
    }
}

// Inverse of freqScalePos.
inline double freqScaleHz(int scale, double pos) {
    switch (scale) {
        case FreqScaleLinear:  return pos;
        case FreqScaleSoftLog: return kSoftLogCornerHz * (std::pow(10.0, pos) - 1.0);
        default:               return std::pow(10.0, pos);
    }
}

// How bar levels are smoothed over time
enum SmoothingMode {
    SmoothingAttackDecay = 0,   // Fast attack, slower decay, applied to the dB display value
    SmoothingRms = 1,           // Exponential average of power per FFT bin (RTA-style)
    SmoothingPeak = 2           // Instant rise, linear fall at the Release rate (hardware RTA)
};

// How the spectrum is drawn
enum DrawMode {
    DrawModeBars = 0,       // Discrete frequency bars
    DrawModeCurve = 1       // Continuous filled curve across all frequencies
};

// What the curve draw mode shows
enum CurveStyle {
    CurveStyleFilled = 0,        // Line over a gradient-filled area
    CurveStyleLine = 1,          // Line only
    CurveStyleColorBars = 2,     // Full-height stripes, brighter where the band is louder
    CurveStyleLineColorBars = 3  // Line, with the stripes filling the area under it
};

// Overall component orientation
enum Orientation {
    OrientationHorizontal = 0, // Frequency along X, magnitude grows up
    OrientationVertical = 1    // Frequency along Y, magnitude grows sideways
};

// FFT analysis window
enum WindowType {
    WindowHann = 0,             // Good all-round choice; -31 dB first sidelobe
    WindowBlackmanHarris = 1    // 4-term, -92 dB sidelobes: clean floor, wider peaks
};

// How the spectrum is measured
enum Analysis {
    AnalysisFft = 0,         // Windowed FFT
    AnalysisFilterBank = 1   // One band-pass filter per fractional-octave band (core/spectrum/FilterBank.h)
};

// Which channels the spectrum shows ("Channels" in the preferences)
enum StereoMode {
    StereoMono = 0,     // Mid (L+R)/2 only
    StereoMidSide = 1,  // Mid, plus the side (L-R)/2 as a second line
    StereoLeft = 2,     // Left channel only
    StereoRight = 3,    // Right channel only
    StereoLouder = 4    // At each frequency the louder of left and right
};

// Which colour pair the panel draws with: the one for foobar2000's
// appearance, or always the light or the dark one
enum ColorMode {
    ColorModeSystem = 0,
    ColorModeLight = 1,
    ColorModeDark = 2
};

// --- Defaults ---
constexpr int      kBarCountAuto      = 0;       // Bar count follows the view size
constexpr int      kDefaultBarCount   = 96;      // Number of frequency bars in Bars mode
constexpr double   kAutoBarPitch      = 2.0;     // Auto: points per bar along the frequency axis
constexpr double   kCurvePointPitch   = 1.0;     // Curve mode: points per curve knot (Bars setting not used)
constexpr int      kMaxBarCount       = 2048;
constexpr int      kDefaultFftSize    = 2048;    // FFT window (power of 2)
constexpr int      kDefaultBarStyle   = BarStyleGradient;
constexpr int      kDefaultFreqScale  = FreqScaleSoftLog;
constexpr int      kDefaultDrawMode   = DrawModeCurve;
constexpr int      kDefaultCurveStyle = CurveStyleLineColorBars;
constexpr int      kDefaultColorBarBrightness = 76; // Strength of the loudest color bar, % (10-100)
constexpr int      kDefaultOrientation = OrientationHorizontal;
constexpr int      kDefaultMinHz      = 20;      // Lowest displayed frequency
constexpr int      kDefaultMaxHz      = 20000;   // Highest displayed frequency
constexpr int      kDefaultGapPercent = 2;       // Gap between bars, % of slot width
constexpr int      kDefaultSmoothing  = 82;      // Attack/decay smoothing 0-100 (higher = smoother)
constexpr int      kDefaultSmoothingMode = SmoothingRms;
constexpr int      kDefaultRmsMs      = 255;     // RMS mode: power averaging time constant (ms); falls up to ~17 dB/s
constexpr int      kMaxRmsMs          = 500;
constexpr int      kDefaultReleaseDbPerSec = 20; // Peak smoothing: how fast levels fall (dB/s)
constexpr int      kMinReleaseDbPerSec = 3;
constexpr int      kMaxReleaseDbPerSec = 60;
constexpr int      kDefaultSlopeTenths = 10;      // Spectral slope around 1 kHz, in 0.1 dB/octave
constexpr int      kMaxSlopeTenths    = 60;
constexpr int      kDefaultShadowFallSpeed = 76; // Shadow band fall speed 0-100 (higher = faster)
constexpr int      kDefaultPeakFallDbPerSec = 12; // Peak line steady fall after its hold (dB/s)
constexpr int      kMinPeakFallDbPerSec = 1;
constexpr int      kMaxPeakFallDbPerSec = 60;
constexpr int      kDefaultPeakHoldMs = 920;     // Peak line hold time before it starts falling (ms)
constexpr int      kMaxPeakHoldMs     = 2000;
constexpr int      kDefaultTopDb      = 0;       // Level at the top of the display (dB)
constexpr int      kMinTopDb          = -60;
constexpr int      kMaxTopDb          = 0;
constexpr int      kDefaultRangeDb    = 90;      // dB from the top of the display to the bottom
constexpr int      kRangeDbChoices[]  = { 50, 60, 80, 90, 120 };
constexpr bool     kDefaultPeakHold   = true;    // Show falling peak caps
constexpr bool     kDefaultPeakHoldForever = false; // Peaks stay at the highest level until clicked
constexpr bool     kDefaultShowDbGuides = true;  // Show dB scale on the right edge
constexpr bool     kDefaultShowFreqAxis = true;  // Show frequency labels/gridlines
constexpr bool     kDefaultShowLegend = false;   // Live / Peak hold legend in Curve mode
constexpr bool     kDefaultShadowFill = true;    // Slow-decaying dim fill behind bars
constexpr bool     kDefaultLedSegments = false;  // Bars mode: bars split into LED segments
constexpr int      kDefaultLedGlowMs  = 500;     // LED bars: afterglow of a segment the level has left (ms)
constexpr int      kLedGlowMsChoices[] = { 0, 250, 500, 1000 };   // 0 = no afterglow
constexpr int      kDefaultGridOpacity = 60;     // Grid line opacity 0-100
constexpr int      kDefaultTheme = 12;           // Color preset index (0 = Custom, 12 = P3 amber)
constexpr bool     kDefaultGlassBackground = false;
constexpr int      kDefaultColorMode  = ColorModeSystem;
constexpr int      kDefaultStereoMode = StereoMono;
constexpr int      kDefaultWindow     = WindowBlackmanHarris;
constexpr int      kFftSizes[]        = { 1024, 2048, 4096, 8192, 16384, 32768 };
constexpr int      kDefaultCurveOctaveFraction = 0;  // Curve detail: 0 = full, N = 1/N-octave smoothing
constexpr int      kCurveOctaveFractions[] = { 0, 24, 12, 6, 3 };  // popup order
constexpr int      kDefaultAnalysis   = AnalysisFft;
constexpr int      kDefaultFilterBankFraction = 3;   // Filter bank: 1/3 octave
constexpr int      kFilterBankFractions[] = { 1, 3, 6, 12 };  // bands per octave, popup order

// The fixed dB window up to 0.3.0, before Top and Range were settings. Only the
// peak fall migration still converts against it.
constexpr float    kDisplayFloorDb = -80.0f;     // mapped to bar height 0
constexpr float    kDisplayCeilDb  = 0.0f;       // mapped to bar height 1

// Default colors (ARGB): the P3 amber theme
constexpr uint32_t kDefaultBarColorLight = 0xFFB86A00;
constexpr uint32_t kDefaultBgColorLight  = 0xFFF7F3EA;
constexpr uint32_t kDefaultBarColorDark  = 0xFFFFB000;
constexpr uint32_t kDefaultBgColorDark   = 0xFF130F07;
constexpr uint32_t kDefaultGridColorLight = 0xFF7D6E55;
constexpr uint32_t kDefaultGridColorDark  = 0xFFE8D4AE;

// As it is stored, or the default.
int getNumber(SettingsStore& store, const char* key, int fallback);

// RMS averaging time in ms. Up to 0.3.0 RMS mode had no key of its own and read
// "smoothing" at 2 ms per step; a user who picked RMS there keeps that time
// until they move the slider, everyone else starts at the default. Never
// written back.
int getRmsMs(SettingsStore& store);

// Peak smoothing's release in dB/s.
int getReleaseDbPerSec(SettingsStore& store);

// Peak line fall rate in dB/s. Up to 0.3.0 the peak fell with accelerating
// "gravity" set by a 0-100 speed; a stored speed converts to the steady rate
// that covers the same first 20 dB in the same time. Never written back.
int getPeakFallDbPerSec(SettingsStore& store);

// Display window: the level at the top and the dB span down to the bottom.
// Shared by the analyzer (scaling) and the view (dB guides) so they line up.
int getTopDb(SettingsStore& store);
int getRangeDb(SettingsStore& store);

// These give a known value whatever is stored.
int getSmoothingMode(SettingsStore& store);         // others read as Attack / decay
int getStereoMode(SettingsStore& store);            // others read as Mono
int getWindowType(SettingsStore& store);
int getColorMode(SettingsStore& store);
// Whether the panel is always light (false) or dark (true), whatever
// foobar2000's appearance is; nothing: as foobar2000. `honoured` is
// SlotPresentation::honourColourPin. The appearance around the picture has to
// follow, so that system colours and glass match the colour pair drawn.
std::optional<bool> pinnedDark(int colorMode, bool honoured);
int getCurveOctaveFraction(SettingsStore& store);   // 0 = full detail
int getAnalysis(SettingsStore& store);
int getLedGlowMs(SettingsStore& store);             // 0 = no afterglow
int getFilterBankFraction(SettingsStore& store);

// What the panel draws, worked out from the stored settings. The analyzer
// settings, the view (layout, axis, labels) and the preferences (which rows
// apply) all read it, so they agree on the filter bank's Bars mode, where
// bars are bands rather than slices of the axis.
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
DisplaySettings getDisplaySettings(SettingsStore& store);

// What the analyzer works by.
struct EngineSettings {
    int    analysis   = 0;       // Analysis
    int    bandFraction = 3;     // filter bank: bands per octave (1, 3, 6 or 12)
    int    drawMode   = 0;       // DrawMode; filter bank: Bars reads one band per bar
    int    barCount   = 48;
    int    fftSize    = 4096;    // power of 2
    int    window     = 0;       // WindowType
    int    minHz      = 40;
    int    maxHz      = 18000;
    int    smoothing  = 60;      // attack/decay: 0-100, higher = smoother
    int    smoothingMode = 0;    // SmoothingMode
    int    rmsMs      = 125;     // RMS: power averaging time constant (ms)
    int    stereoMode = 0;       // StereoMode
    int    octaveFraction = 0;   // 0 = per-bin detail, N = average power over 1/N octave per bar
    float  slopeDbPerOct = 0.0f; // level tilt around 1 kHz (0 = flat)
    int    freqScale  = 0;       // FreqScale
    bool   peakHold    = true;
    bool   peakHoldForever = false;  // peaks stay at the highest level until resetPeaks()
    float  topDb      = 0.0f;    // level at bar height 1
    float  rangeDb    = 80.0f;   // dB from bar height 1 down to 0

    // Fall dynamics (concrete rates per 1/60 s frame; the UI maps friendly
    // 0-100 sliders to these). Each layer should fall slower than the one below.
    float  shadowFall    = 0.012f;   // shadow band linear fall per frame
    float  peakFall      = 0.0025f;  // peak line linear fall per frame, after its hold
    float  peakHoldSec   = 0.4f;     // how long a peak holds before falling
    float  releaseFall   = 0.0037f;  // Peak smoothing: bar linear fall per frame
};
// `viewBars` is the bar or point count that fits the view, taken when the
// count follows it.
EngineSettings getEngineSettings(SettingsStore& store, int viewBars);

// What the view draws by. Colours are ARGB, read as Display P3.
struct ViewSettings {
    DisplaySettings display;
    int barStyle = kDefaultBarStyle;
    int curveStyle = kDefaultCurveStyle;
    int colorBarBrightness = kDefaultColorBarBrightness;   // strength of the loudest color bar, %
    bool vertical = false;
    int gapPercent = kDefaultGapPercent;
    bool peakHold = kDefaultPeakHold;
    bool shadowFill = kDefaultShadowFill;
    bool ledSegments = kDefaultLedSegments;       // Bars mode; then the afterglow replaces the shadow
    int ledGlowMs = kDefaultLedGlowMs;
    bool showDbGuides = kDefaultShowDbGuides;
    int topDb = kDefaultTopDb;
    int rangeDb = kDefaultRangeDb;
    bool showFreqAxis = kDefaultShowFreqAxis;
    bool showLegend = kDefaultShowLegend;
    int gridOpacity = kDefaultGridOpacity;
    bool glass = kDefaultGlassBackground;
    int colorMode = kDefaultColorMode;
    std::uint32_t barColorLight = kDefaultBarColorLight, bgColorLight = kDefaultBgColorLight, gridColorLight = kDefaultGridColorLight;
    std::uint32_t barColorDark = kDefaultBarColorDark, bgColorDark = kDefaultBgColorDark, gridColorDark = kDefaultGridColorDark;
};
ViewSettings getViewSettings(SettingsStore& store);

JL_COMPONENT_END
