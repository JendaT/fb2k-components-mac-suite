#include "spectrum/SpectrumSettings.h"
#include <algorithm>
#include "common/Numbers.h"

JL_COMPONENT_BEGIN(spectrum)

namespace {
template <std::size_t N> int oneOf(const int (&choices)[N], std::int64_t stored, int fallback) {
    for (int choice : choices) {
        if (stored == choice) return choice;
    }
    return fallback;
}
int within(std::int64_t v, int low, int high) {
    return static_cast<int>(std::max<std::int64_t>(low, std::min<std::int64_t>(v, high)));
}
}

int getNumber(SettingsStore& store, const char* key, int fallback) {
    return static_cast<int>(store.getInt(key, fallback));
}

int getRmsMs(SettingsStore& store) {
    std::int64_t ms = store.getInt(kKeyRmsMs, -1);
    if (ms < 0) {
        ms = store.getInt(kKeySmoothingMode, -1) == SmoothingRms
            ? store.getInt(kKeySmoothing, 60) * 2   // 60 was the 0.3.0 default
            : kDefaultRmsMs;
    }
    return within(ms, 0, kMaxRmsMs);
}

int getReleaseDbPerSec(SettingsStore& store) {
    return within(store.getInt(kKeyReleaseDbPerSec, kDefaultReleaseDbPerSec), kMinReleaseDbPerSec, kMaxReleaseDbPerSec);
}

int getPeakFallDbPerSec(SettingsStore& store) {
    std::int64_t rate = store.getInt(kKeyPeakFallDbPerSec, -1);
    if (rate < 0) {
        const std::int64_t speed = store.getInt(kKeyPeakFallSpeed, -1);
        if (speed >= 0) {
            const double range = kDisplayCeilDb - kDisplayFloorDb;
            const double gravityDb = (0.0001 + static_cast<double>(speed) / 100.0 * 0.0027) * range;  // dB per 1/60 s frame^2
            const double frames = std::sqrt(2.0 * 20.0 / gravityDb);
            rate = num::toInt64(std::round(20.0 * 60.0 / frames));
        } else {
            rate = kDefaultPeakFallDbPerSec;
        }
    }
    return within(rate, kMinPeakFallDbPerSec, kMaxPeakFallDbPerSec);
}

int getTopDb(SettingsStore& store) { return within(store.getInt(kKeyTopDb, kDefaultTopDb), kMinTopDb, kMaxTopDb); }

int getRangeDb(SettingsStore& store) {
    return oneOf(kRangeDbChoices, store.getInt(kKeyRangeDb, kDefaultRangeDb), kDefaultRangeDb);
}

int getSmoothingMode(SettingsStore& store) {
    const std::int64_t mode = store.getInt(kKeySmoothingMode, kDefaultSmoothingMode);
    return mode == SmoothingRms || mode == SmoothingPeak ? static_cast<int>(mode) : SmoothingAttackDecay;
}

int getStereoMode(SettingsStore& store) {
    const std::int64_t mode = store.getInt(kKeyStereoMode, kDefaultStereoMode);
    return mode >= StereoMono && mode <= StereoLouder ? static_cast<int>(mode) : StereoMono;
}

int getWindowType(SettingsStore& store) {
    return store.getInt(kKeyWindow, kDefaultWindow) == WindowBlackmanHarris ? WindowBlackmanHarris : WindowHann;
}

int getColorMode(SettingsStore& store) {
    const std::int64_t mode = store.getInt(kKeyColorMode, kDefaultColorMode);
    return mode >= ColorModeSystem && mode <= ColorModeDark ? static_cast<int>(mode) : kDefaultColorMode;
}

std::optional<bool> pinnedDark(int colorMode, bool honoured) {
    if (!honoured || colorMode == ColorModeSystem) return std::nullopt;
    return colorMode == ColorModeDark;
}

int getCurveOctaveFraction(SettingsStore& store) {
    return oneOf(kCurveOctaveFractions, store.getInt(kKeyCurveOctaveFraction, kDefaultCurveOctaveFraction), kDefaultCurveOctaveFraction);
}

int getAnalysis(SettingsStore& store) {
    return store.getInt(kKeyAnalysis, kDefaultAnalysis) == AnalysisFilterBank ? AnalysisFilterBank : AnalysisFft;
}

int getLedGlowMs(SettingsStore& store) {
    return oneOf(kLedGlowMsChoices, store.getInt(kKeyLedGlowMs, kDefaultLedGlowMs), kDefaultLedGlowMs);
}

int getFilterBankFraction(SettingsStore& store) {
    return oneOf(kFilterBankFractions, store.getInt(kKeyFilterBankFraction, kDefaultFilterBankFraction), kDefaultFilterBankFraction);
}

DisplaySettings getDisplaySettings(SettingsStore& store) {
    DisplaySettings d;
    d.analysis = getAnalysis(store);
    d.bandFraction = getFilterBankFraction(store);
    d.drawMode = store.getInt(kKeyDrawMode, kDefaultDrawMode) == DrawModeCurve ? DrawModeCurve : DrawModeBars;
    d.freqScale = getNumber(store, kKeyFreqScale, kDefaultFreqScale);
    d.minHz = std::max(10, getNumber(store, kKeyMinHz, kDefaultMinHz));
    d.maxHz = std::max(d.minHz + 100, getNumber(store, kKeyMaxHz, kDefaultMaxHz));
    const std::int64_t bars = store.getInt(kKeyBarCount, kDefaultBarCount);

    if (d.analysis == AnalysisFilterBank && d.drawMode == DrawModeBars) {
        // One bar per band, as many as the range holds, on a log axis that runs
        // from the first band's lower edge to the last band's upper edge, so
        // evenly spaced bars line up with the bands. Not limited to Nyquist:
        // a band above it stays in place and reads zero.
        d.bands = filterbank::bandTable(d.bandFraction, d.minHz, d.maxHz);
        d.freqScale = FreqScaleLog;
        d.fixedScale = true;
        d.autoBars = false;
        d.barCount = static_cast<int>(d.bands.size());
        d.axisMinHz = d.bands.front().f1;
        d.axisMaxHz = d.bands.back().f2;
        d.nyquistCap = false;
        return d;
    }
    // Curve mode always follows the view; Bars only when set to Auto.
    d.autoBars = bars == kBarCountAuto || d.drawMode == DrawModeCurve;
    d.barCount = static_cast<int>(bars);
    d.axisMinHz = d.minHz;
    d.axisMaxHz = d.maxHz;
    return d;
}

EngineSettings getEngineSettings(SettingsStore& store, int viewBars) {
    EngineSettings s;
    // Curve mode always draws at the view's full resolution (Curve detail
    // smooths it instead); the Bars setting only applies to Bars mode, and
    // in filter-bank Bars mode there is one bar per band.
    const DisplaySettings d = getDisplaySettings(store);
    s.analysis = d.analysis;
    s.bandFraction = d.bandFraction;
    s.drawMode = d.drawMode;
    s.barCount = d.autoBars ? viewBars : d.barCount;
    // Curve detail averages FFT bins; filter-bank bands are fractional-octave already.
    s.octaveFraction = d.drawMode == DrawModeCurve && d.analysis == AnalysisFft ? getCurveOctaveFraction(store) : 0;
    s.fftSize = getNumber(store, kKeyFftSize, kDefaultFftSize);
    s.window = getWindowType(store);
    s.minHz = d.minHz;
    s.maxHz = d.maxHz;
    s.smoothing = getNumber(store, kKeySmoothing, kDefaultSmoothing);
    s.smoothingMode = getSmoothingMode(store);
    s.rmsMs = getRmsMs(store);
    s.stereoMode = getStereoMode(store);
    s.slopeDbPerOct = static_cast<float>(store.getInt(kKeySlopeTenths, kDefaultSlopeTenths)) / 10.0f;
    s.freqScale = d.freqScale;
    s.peakHold = store.getBool(kKeyPeakHold, kDefaultPeakHold);
    s.peakHoldForever = store.getBool(kKeyPeakHoldForever, kDefaultPeakHoldForever);
    s.topDb = static_cast<float>(getTopDb(store));
    s.rangeDb = static_cast<float>(getRangeDb(store));

    // Friendly 0-100 sliders and ms to concrete rates per 1/60 s frame.
    const double shadowSpeed = static_cast<double>(store.getInt(kKeyShadowFallSpeed, kDefaultShadowFallSpeed)) / 100.0;
    const int peakHoldMs = within(store.getInt(kKeyPeakHoldMs, kDefaultPeakHoldMs), 0, kMaxPeakHoldMs);
    s.shadowFall = static_cast<float>(0.001 + shadowSpeed * 0.0275);   // ~0.001 (slow) .. 0.0285 (fast)
    if (s.smoothingMode == SmoothingRms && s.rmsMs > 0) {
        // An RMS curve falls at most 10*log10(e)/tau dB/s (power decaying with
        // nothing coming in), slow enough that most fixed shadow rates would
        // fall faster and stay hidden under it. Scale the slider to 15-90% of
        // that rate so the shadow always trails the curve.
        const double curveFallDbPerSec = 10.0 * std::log10(std::exp(1.0)) / (s.rmsMs / 1000.0);
        const double curveFall = curveFallDbPerSec / 60.0 / s.rangeDb;
        s.shadowFall = static_cast<float>(curveFall * (0.15 + 0.75 * shadowSpeed));
    }
    const double releaseFall = getReleaseDbPerSec(store) / 60.0 / s.rangeDb;
    s.releaseFall = static_cast<float>(releaseFall);
    // Peak smoothing falls about as fast as the fixed shadow rates, so the
    // slider is scaled to its release in the same way.
    if (s.smoothingMode == SmoothingPeak) s.shadowFall = static_cast<float>(releaseFall * (0.15 + 0.75 * shadowSpeed));
    s.peakFall = static_cast<float>(getPeakFallDbPerSec(store) / 60.0 / s.rangeDb);
    s.peakHoldSec = static_cast<float>(peakHoldMs / 1000.0);
    return s;
}

ViewSettings getViewSettings(SettingsStore& store) {
    const auto colour = [&](const char* key, std::uint32_t fallback) { return static_cast<std::uint32_t>(store.getInt(key, fallback)); };
    ViewSettings v;
    v.display = getDisplaySettings(store);
    v.barStyle = getNumber(store, kKeyBarStyle, kDefaultBarStyle);
    v.curveStyle = getNumber(store, kKeyCurveStyle, kDefaultCurveStyle);
    v.colorBarBrightness = getNumber(store, kKeyColorBarBrightness, kDefaultColorBarBrightness);
    v.vertical = store.getInt(kKeyOrientation, kDefaultOrientation) == OrientationVertical;
    v.gapPercent = getNumber(store, kKeyGapPercent, kDefaultGapPercent);
    v.peakHold = store.getBool(kKeyPeakHold, kDefaultPeakHold);
    v.shadowFill = store.getBool(kKeyShadowFill, kDefaultShadowFill);
    v.ledSegments = store.getBool(kKeyLedSegments, kDefaultLedSegments);
    v.ledGlowMs = getLedGlowMs(store);
    v.showDbGuides = store.getBool(kKeyShowDbGuides, kDefaultShowDbGuides);
    v.topDb = getTopDb(store);
    v.rangeDb = getRangeDb(store);
    v.showFreqAxis = store.getBool(kKeyShowFreqAxis, kDefaultShowFreqAxis);
    v.showLegend = store.getBool(kKeyShowLegend, kDefaultShowLegend);
    v.gridOpacity = getNumber(store, kKeyGridOpacity, kDefaultGridOpacity);
    v.glass = store.getBool(kKeyGlassBackground, kDefaultGlassBackground);
    v.colorMode = getColorMode(store);
    v.barColorLight = colour(kKeyBarColorLight, kDefaultBarColorLight);
    v.bgColorLight = colour(kKeyBgColorLight, kDefaultBgColorLight);
    v.gridColorLight = colour(kKeyGridColorLight, kDefaultGridColorLight);
    v.barColorDark = colour(kKeyBarColorDark, kDefaultBarColorDark);
    v.bgColorDark = colour(kKeyBgColorDark, kDefaultBgColorDark);
    v.gridColorDark = colour(kKeyGridColorDark, kDefaultGridColorDark);
    return v;
}

JL_COMPONENT_END
