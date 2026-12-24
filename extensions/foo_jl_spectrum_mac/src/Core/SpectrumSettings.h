//
//  SpectrumSettings.h
//  foo_jl_spectrum_mac
//
//  What the settings can be: enums, limits and defaults, and the frequency
//  scales. No SDK.
//

#pragma once

#include <cmath>
#include <cstdint>

namespace spectrum_config {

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
    SmoothingRms = 1            // Exponential average of power per FFT bin (RTA-style)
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

// Which channels the spectrum shows
enum StereoMode {
    StereoMono = 0,     // Mid (L+R)/2 only
    StereoMidSide = 1   // Mid, plus the side (L-R)/2 as a second line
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
constexpr int      kRangeDbChoices[]  = { 60, 80, 90, 120 };
constexpr bool     kDefaultPeakHold   = true;    // Show falling peak caps
constexpr bool     kDefaultShowDbGuides = true;  // Show dB scale on the right edge
constexpr bool     kDefaultShowFreqAxis = true;  // Show frequency labels/gridlines
constexpr bool     kDefaultShowLegend = false;   // Live / Peak hold legend in Curve mode
constexpr bool     kDefaultShadowFill = true;    // Slow-decaying dim fill behind bars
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

} // namespace spectrum_config
