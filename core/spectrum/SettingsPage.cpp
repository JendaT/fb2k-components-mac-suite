#include "spectrum/SettingsPage.h"
#include <algorithm>
#include "common/Numbers.h"
#include "spectrum/SpectrumThemes.h"

JL_COMPONENT_BEGIN(spectrum)

namespace {
using Kind = SettingRow::Kind;
using Choices = std::vector<std::pair<std::int64_t, std::string>>;
using Rule = std::function<bool(SettingsStore&)>;

bool curveMode(SettingsStore& store) { return getNumber(store, kKeyDrawMode, kDefaultDrawMode) == DrawModeCurve; }
bool barsMode(SettingsStore& store) { return !curveMode(store); }
bool filterBank(SettingsStore& store) { return getAnalysis(store) == AnalysisFilterBank; }
bool fft(SettingsStore& store) { return !filterBank(store); }
bool rms(SettingsStore& store) { return getSmoothingMode(store) == SmoothingRms; }
bool peakSmoothing(SettingsStore& store) { return getSmoothingMode(store) == SmoothingPeak; }
bool colorBarStyle(SettingsStore& store) {
    const int style = getNumber(store, kKeyCurveStyle, kDefaultCurveStyle);
    return curveMode(store) && (style == CurveStyleColorBars || style == CurveStyleLineColorBars);
}
bool ledBars(SettingsStore& store) { return barsMode(store) && store.getBool(kKeyLedSegments, kDefaultLedSegments); }
bool hasShadow(SettingsStore& store) { return !colorBarStyle(store) && !ledBars(store); }
// Color bars without a line: no peak line and no legend either.
bool colorBarsOnly(SettingsStore& store) {
    return curveMode(store) && getNumber(store, kKeyCurveStyle, kDefaultCurveStyle) == CurveStyleColorBars;
}
bool hasLine(SettingsStore& store) { return !colorBarsOnly(store); }
bool peaksOn(SettingsStore& store) { return store.getBool(kKeyPeakHold, kDefaultPeakHold) && hasLine(store); }
// Peaks held until clicked neither hold for a time nor fall.
bool peaksFall(SettingsStore& store) { return peaksOn(store) && !store.getBool(kKeyPeakHoldForever, kDefaultPeakHoldForever); }
std::string peaksOffNote(SettingsStore& store) { return colorBarsOnly(store) ? "Not drawn with color bars" : "Show peaks is off"; }
std::string peaksStayNote(SettingsStore& store) { return peaksOn(store) ? "Held until clicked" : peaksOffNote(store); }

SettingRow heading(const char* label) {
    SettingRow r;
    r.kind = Kind::Heading;
    r.id = r.label = label;
    return r;
}
SettingRow keyed(Kind kind, const char* key, std::int64_t fallback, const char* label, const char* help) {
    SettingRow r;
    r.kind = kind;
    r.id = r.key = key;
    r.fallback = static_cast<double>(fallback);
    r.label = label;
    r.help = help;
    return r;
}
// Its value is read as the panel reads it, as an int.
SettingRow numbered(Kind kind, const char* key, int fallback, const char* label, const char* help) {
    SettingRow r = keyed(kind, key, fallback, label, help);
    r.read = [key, fallback](SettingsStore& store) { return static_cast<double>(getNumber(store, key, fallback)); };
    return r;
}
SettingRow choice(const char* key, int fallback, const char* label, Choices choices, const char* help = "") {
    SettingRow r = numbered(Kind::Choice, key, fallback, label, help);
    r.choices = std::move(choices);
    return r;
}
SettingRow toggle(const char* key, bool fallback, const char* label, const char* help = "") {
    return keyed(Kind::Toggle, key, fallback ? 1 : 0, label, help);
}
SettingRow slider(const char* key, int fallback, const char* label, int low, int high, const char* unit, const char* help = "") {
    SettingRow r = numbered(Kind::Slider, key, fallback, label, help);
    r.low = low;
    r.high = high;
    r.step = 1;
    r.unit = unit;
    return r;
}
// An emptied field counts as 0, which the limits of the drawn range then catch.
SettingRow frequency(const char* key, int fallback, const char* label, int low, int high, const char* help = "") {
    SettingRow r = numbered(Kind::Integer, key, fallback, label, help);
    r.low = low;
    r.high = high;
    r.unit = "Hz";
    r.accepts = [low, high](SettingsStore&, double v) { return v == 0 || (v >= low && v <= high); };
    return r;
}
SettingRow colour(const char* key, std::uint32_t fallback, const char* label, const char* which) {
    SettingRow r = keyed(Kind::Colour, key, fallback, label, "");
    r.unit = which;
    r.write = [key](SettingsStore& store, double v) {
        store.setInt(key, num::toInt64(v));
        store.setInt(kKeyTheme, 0);   // no longer what the theme gives
    };
    return r;
}
SettingRow shownIf(Rule rule, SettingRow r) {
    r.visible = std::move(rule);
    return r;
}
SettingRow enabledIf(Rule rule, SettingRow r) {
    r.enabled = std::move(rule);
    return r;
}
SettingRow readBy(int (*get)(SettingsStore&), SettingRow r) {
    r.read = [get](SettingsStore& store) { return static_cast<double>(get(store)); };
    return r;
}
template <std::size_t N> Choices numbers(const int (&values)[N], const char* unit = "") {
    Choices out;
    for (const int v : values) out.emplace_back(v, std::to_string(v) + unit);
    return out;
}
template <std::size_t N> Choices octaves(const int (&fractions)[N]) {
    Choices out;
    for (const int f : fractions) out.emplace_back(f, f == 0 ? "Full" : f == 1 ? "1 octave" : "1/" + std::to_string(f) + " octave");
    return out;
}

// Every setting to its default. Glass background and Use (which color pair
// is drawn) are left alone: they fit the panel to its window, not part of the
// analyzer's look the presets describe.
void writeDefaults(SettingsStore& store) {
    store.setInt(kKeyAnalysis, kDefaultAnalysis);
    store.setInt(kKeyFilterBankFraction, kDefaultFilterBankFraction);
    store.setInt(kKeyDrawMode, kDefaultDrawMode);
    store.setInt(kKeyCurveStyle, kDefaultCurveStyle);
    store.setInt(kKeyCurveOctaveFraction, kDefaultCurveOctaveFraction);
    store.setInt(kKeyColorBarBrightness, kDefaultColorBarBrightness);
    store.setInt(kKeyBarCount, kDefaultBarCount);
    store.setInt(kKeyBarStyle, kDefaultBarStyle);
    store.setInt(kKeyGapPercent, kDefaultGapPercent);
    store.setInt(kKeyOrientation, kDefaultOrientation);
    store.setInt(kKeyTopDb, kDefaultTopDb);
    store.setInt(kKeyRangeDb, kDefaultRangeDb);
    store.setBool(kKeyPeakHold, kDefaultPeakHold);
    store.setBool(kKeyPeakHoldForever, kDefaultPeakHoldForever);
    store.setBool(kKeyShadowFill, kDefaultShadowFill);
    store.setBool(kKeyLedSegments, kDefaultLedSegments);
    store.setInt(kKeyLedGlowMs, kDefaultLedGlowMs);
    store.setBool(kKeyShowDbGuides, kDefaultShowDbGuides);
    store.setBool(kKeyShowFreqAxis, kDefaultShowFreqAxis);
    store.setBool(kKeyShowLegend, kDefaultShowLegend);
    store.setInt(kKeyFftSize, kDefaultFftSize);
    store.setInt(kKeyWindow, kDefaultWindow);
    store.setInt(kKeyStereoMode, kDefaultStereoMode);
    store.setInt(kKeyFreqScale, kDefaultFreqScale);
    store.setInt(kKeyMinHz, kDefaultMinHz);
    store.setInt(kKeyMaxHz, kDefaultMaxHz);
    store.setInt(kKeySlopeTenths, kDefaultSlopeTenths);
    store.setInt(kKeySmoothingMode, kDefaultSmoothingMode);
    store.setInt(kKeySmoothing, kDefaultSmoothing);
    store.setInt(kKeyRmsMs, kDefaultRmsMs);
    store.setInt(kKeyReleaseDbPerSec, kDefaultReleaseDbPerSec);
    store.setInt(kKeyShadowFallSpeed, kDefaultShadowFallSpeed);
    store.setInt(kKeyPeakFallDbPerSec, kDefaultPeakFallDbPerSec);
    store.setInt(kKeyPeakHoldMs, kDefaultPeakHoldMs);
    store.setInt(kKeyGridOpacity, kDefaultGridOpacity);
    store.setInt(kKeyTheme, kDefaultTheme);
    store.setInt(kKeyBarColorLight, kDefaultBarColorLight);
    store.setInt(kKeyBgColorLight, kDefaultBgColorLight);
    store.setInt(kKeyGridColorLight, kDefaultGridColorLight);
    store.setInt(kKeyBarColorDark, kDefaultBarColorDark);
    store.setInt(kKeyBgColorDark, kDefaultBgColorDark);
    store.setInt(kKeyGridColorDark, kDefaultGridColorDark);
}

// P31 Spectrum's, each on top of the defaults.
struct Preset {
    const char* name;
    std::vector<std::pair<const char*, int>> values;
};
const std::vector<Preset>& presets() {
    static const std::vector<Preset> all = {
        {"Default", {}},
        {"Classic bars", {{kKeyDrawMode, DrawModeBars}, {kKeyBarCount, 48}, {kKeySmoothingMode, SmoothingAttackDecay},
                          {kKeySmoothing, 60}, {kKeyFreqScale, FreqScaleLog}}},
        {"RTA, 1/3 octave", {{kKeyCurveStyle, CurveStyleFilled}, {kKeyCurveOctaveFraction, 3}, {kKeyFreqScale, FreqScaleLog},
                             {kKeyFftSize, 8192}, {kKeyRmsMs, 500}}},
        {"Filter bank, 1/3 octave", {{kKeyAnalysis, AnalysisFilterBank}, {kKeyFilterBankFraction, 3}, {kKeyDrawMode, DrawModeBars},
                                     {kKeySmoothingMode, SmoothingRms}, {kKeyRmsMs, 250}, {kKeySlopeTenths, 0}, {kKeyPeakHold, 1}}},
        {"Fine detail", {{kKeyCurveStyle, CurveStyleLine}, {kKeyCurveOctaveFraction, 0}, {kKeyFftSize, 16384},
                         {kKeyWindow, WindowBlackmanHarris}, {kKeyFreqScale, FreqScaleLog}, {kKeyRangeDb, 120}}},
        {"Mid + side", {{kKeyStereoMode, StereoMidSide}, {kKeyCurveStyle, CurveStyleLine}, {kKeyCurveOctaveFraction, 12}}},
        // Like a hardware 1/3-octave analyzer: levels up at once and down at
        // 20 dB/s, peaks held 2 s and then falling at 15 dB/s.
        {"Hardware RTA", {{kKeyAnalysis, AnalysisFilterBank}, {kKeyFilterBankFraction, 3}, {kKeyDrawMode, DrawModeBars}, {kKeyLedSegments, 1},
                          {kKeyLedGlowMs, 500}, {kKeySmoothingMode, SmoothingPeak}, {kKeyReleaseDbPerSec, 20}, {kKeyPeakHold, 1},
                          {kKeyPeakHoldMs, 2000}, {kKeyPeakFallDbPerSec, 15}, {kKeyStereoMode, StereoLouder}, {kKeyTopDb, 0},
                          {kKeyRangeDb, 50}, {kKeySlopeTenths, 0}}},
    };
    return all;
}
}

SettingRow presetRow() {
    SettingRow r = keyed(Kind::Choice, "", 0, "Preset", "Replaces every setting (colors included) with the preset's; Default restores all defaults");
    r.id = "preset";
    r.prompt = "Apply preset…";
    for (const Preset& preset : presets()) r.choices.emplace_back(static_cast<std::int64_t>(r.choices.size()), preset.name);
    r.write = [](SettingsStore& store, double index) {
        writeDefaults(store);
        for (const auto& [key, value] : presets()[static_cast<std::size_t>(index)].values) store.setInt(key, value);
    };
    return r;
}

std::vector<SettingRow> settingsRows() {
    std::vector<SettingRow> rows;
    const auto add = [&rows](SettingRow r) -> SettingRow& { return rows.emplace_back(std::move(r)); };

    add(heading("Display"));
    add(choice(kKeyDrawMode, kDefaultDrawMode, "Draw mode", {{DrawModeCurve, "Curve"}, {DrawModeBars, "Bars"}}));
    add(shownIf(curveMode, choice(kKeyCurveStyle, kDefaultCurveStyle, "Curve style",
        {{CurveStyleFilled, "Filled"}, {CurveStyleLine, "Line"}, {CurveStyleColorBars, "Color bars"}, {CurveStyleLineColorBars, "Line + color bars"}},
        "Color bars are stripes that get brighter where a frequency is louder")));
    add(shownIf([](SettingsStore& s) { return curveMode(s) && !filterBank(s); }, readBy(getCurveOctaveFraction,
        choice(kKeyCurveOctaveFraction, kDefaultCurveOctaveFraction, "Curve detail", octaves(kCurveOctaveFractions),
               "Full draws every FFT bin; an octave fraction averages the power around each point for a smoother curve"))));
    add(shownIf(curveMode, enabledIf(colorBarStyle, slider(kKeyColorBarBrightness, kDefaultColorBarBrightness, "Color bar brightness", 10, 100, "%",
        "How strong the loudest color bar gets")))).note = [](SettingsStore&) { return std::string("Color bar styles only"); };
    {
        Choices counts = numbers({16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512});
        counts.insert(counts.begin(), {kBarCountAuto, "Auto"});
        add(shownIf([](SettingsStore& s) { return barsMode(s) && !filterBank(s); },
                    choice(kKeyBarCount, kDefaultBarCount, "Bars", std::move(counts), "Auto draws one bar per 2 points of panel width")));
    }
    add(shownIf(barsMode, choice(kKeyBarStyle, kDefaultBarStyle, "Bar style",
        {{BarStyleSolid, "Solid"}, {BarStyleGradient, "Gradient"}, {BarStyleSpectrum, "Spectrum"}})));
    add(shownIf(barsMode, slider(kKeyGapPercent, kDefaultGapPercent, "Bar gap", 0, 80, "%")));
    add(shownIf(barsMode, toggle(kKeyLedSegments, kDefaultLedSegments, "LED segments",
        "Bars split into segments like a hardware analyzer; unlit segments glow faintly")));
    add(shownIf(ledBars, readBy(getLedGlowMs, choice(kKeyLedGlowMs, kDefaultLedGlowMs, "Afterglow",
        {{0, "Off"}, {250, "0.25 s"}, {500, "0.5 s"}, {1000, "1 s"}},
        "A segment the level has left glows dimly and fades out over this time, like a phosphor. Shorter follows the music more closely"))));
    add(choice(kKeyOrientation, kDefaultOrientation, "Orientation", {{OrientationHorizontal, "Horizontal"}, {OrientationVertical, "Vertical"}}));
    add(readBy(getTopDb, slider(kKeyTopDb, kDefaultTopDb, "Top", kMinTopDb, kMaxTopDb, " dB",
        "Level at the top of the display; lower it to fill the height with quiet music")));
    add(readBy(getRangeDb, choice(kKeyRangeDb, kDefaultRangeDb, "Range", numbers(kRangeDbChoices, " dB"),
        "dB from the top of the display to the bottom")));
    add(enabledIf(hasLine, toggle(kKeyPeakHold, kDefaultPeakHold, "Show peaks",
        "Peak caps in Bars mode, a peak line in Curve mode; not drawn with color bars alone")));
    add(enabledIf(hasShadow, toggle(kKeyShadowFill, kDefaultShadowFill, "Shadow fill",
        "Dim, slow-falling fill behind the levels; not drawn with color bars, and LED bars have Afterglow instead")));
    add(toggle(kKeyShowDbGuides, kDefaultShowDbGuides, "Show dB scale"));
    add(toggle(kKeyShowFreqAxis, kDefaultShowFreqAxis, "Show frequency axis",
        "Frequency gridlines and labels (in Bars mode, each bar's centre frequency)"));
    add(shownIf(curveMode, enabledIf(hasLine, toggle(kKeyShowLegend, kDefaultShowLegend, "Show legend",
        "The Live / Peak hold key in the plot's top-left corner"))));

    add(heading("Analysis"));
    add(readBy(getAnalysis, choice(kKeyAnalysis, kDefaultAnalysis, "Analysis", {{AnalysisFft, "FFT"}, {AnalysisFilterBank, "Filter bank"}},
        "Filter bank measures each band with its own band-pass filter, as hardware real-time analyzers do")));
    add(shownIf(filterBank, readBy(getFilterBankFraction, choice(kKeyFilterBankFraction, kDefaultFilterBankFraction, "Bands",
        octaves(kFilterBankFractions), "Band width: over 20 Hz-20 kHz, 1 octave gives 10 bands and 1/12 octave 120"))));
    {
        SettingRow note;
        note.kind = Kind::Note;
        note.id = "bands_note";
        note.label = "More CPU on hi-res audio";
        note.sameLine = true;
        add(shownIf([](SettingsStore& s) { return filterBank(s) && getFilterBankFraction(s) >= 6; }, std::move(note)));
    }
    add(shownIf(fft, choice(kKeyFftSize, kDefaultFftSize, "FFT size", numbers(kFftSizes),
        "Larger sizes resolve low frequencies better but react more slowly")));
    add(shownIf(fft, readBy(getWindowType, choice(kKeyWindow, kDefaultWindow, "Window",
        {{WindowHann, "Hann"}, {WindowBlackmanHarris, "Blackman-Harris"}},
        "Blackman-Harris keeps loud tones from spilling into quiet neighbours, at the cost of wider peaks"))));
    add(readBy(getStereoMode, choice(kKeyStereoMode, kDefaultStereoMode, "Channels",
        {{StereoMono, "Mono"}, {StereoMidSide, "Mid + side"}, {StereoLeft, "Left"}, {StereoRight, "Right"}, {StereoLouder, "Louder of L / R"}},
        "Mid + side adds the stereo difference (L-R) as a second line. Louder of L / R shows, at each frequency, the louder channel: "
        "a sound panned hard to one side reads its full level, where Mono shows it 6 dB lower")));
    // Filter-bank bars are bands, always on a logarithmic axis.
    add(shownIf([](SettingsStore& s) { return !getDisplaySettings(s).fixedScale; }, choice(kKeyFreqScale, kDefaultFreqScale, "Frequency scale",
        {{FreqScaleLog, "Logarithmic"}, {FreqScaleLinear, "Linear"}, {FreqScaleSoftLog, "Logarithmic (compact bass)"}})));
    add(frequency(kKeyMinHz, kDefaultMinHz, "Lowest frequency", 10, 2000)).write = [](SettingsStore& store, double hz) {
        const int v = static_cast<int>(hz);
        store.setInt(kKeyMinHz, v);
        if (getNumber(store, kKeyMaxHz, kDefaultMaxHz) < v + 100) store.setInt(kKeyMaxHz, v + 100);
    };
    add(frequency(kKeyMaxHz, kDefaultMaxHz, "Highest frequency", 1000, 24000, "Limited to half the sample rate")).write = [](SettingsStore& store, double hz) {
        store.setInt(kKeyMaxHz, std::max(static_cast<int>(hz), getNumber(store, kKeyMinHz, kDefaultMinHz) + 100));
    };
    add(slider(kKeySlopeTenths, kDefaultSlopeTenths, "Slope", 0, kMaxSlopeTenths, "",
        "Tilts the spectrum around 1 kHz so high frequencies read higher")).format = [](double tenths) { return num::fixed(tenths / 10.0, 1) + " dB/oct"; };

    add(heading("Motion"));
    add(readBy(getSmoothingMode, choice(kKeySmoothingMode, kDefaultSmoothingMode, "Smoothing mode",
        {{SmoothingAttackDecay, "Attack / decay"}, {SmoothingRms, "RMS average"}, {SmoothingPeak, "Peak"}},
        "RMS average averages signal power over time, so levels rise and fall evenly like a real-time analyzer. "
        "Peak rises at once and falls at a steady rate, like a hardware analyzer")));
    add(shownIf(peakSmoothing, readBy(getReleaseDbPerSec, slider(kKeyReleaseDbPerSec, kDefaultReleaseDbPerSec, "Release",
        kMinReleaseDbPerSec, kMaxReleaseDbPerSec, " dB/s", "How fast the levels fall; 20 dB/s is a common hardware setting"))));
    add(shownIf([](SettingsStore& s) { return getSmoothingMode(s) == SmoothingAttackDecay; }, slider(kKeySmoothing, kDefaultSmoothing, "Smoothing", 0, 100, "")));
    add(shownIf(rms, readBy(getRmsMs, slider(kKeyRmsMs, kDefaultRmsMs, "Averaging time", 0, kMaxRmsMs, " ms")))).step = 5;
    add(enabledIf([](SettingsStore& s) { return hasShadow(s) && s.getBool(kKeyShadowFill, kDefaultShadowFill); },
        slider(kKeyShadowFallSpeed, kDefaultShadowFallSpeed, "Shadow fall", 0, 100, "", "How fast the shadow falls (higher = faster)")))
        .note = [](SettingsStore& s) { return std::string(colorBarStyle(s) ? "Not drawn with color bars" : ledBars(s) ? "LED bars use Afterglow" : "Shadow fill is off"); };
    add(enabledIf(peaksFall, readBy(getPeakFallDbPerSec, slider(kKeyPeakFallDbPerSec, kDefaultPeakFallDbPerSec, "Peak fall",
        kMinPeakFallDbPerSec, kMaxPeakFallDbPerSec, " dB/s", "How fast peaks fall after their hold")))).note = peaksStayNote;
    {
        SettingRow& hold = add(enabledIf(peaksFall, slider(kKeyPeakHoldMs, kDefaultPeakHoldMs, "Peak hold", 0, kMaxPeakHoldMs, " ms",
            "How long a peak stays before it falls")));
        hold.step = 10;
        hold.note = peaksStayNote;
    }
    add(enabledIf(peaksOn, toggle(kKeyPeakHoldForever, kDefaultPeakHoldForever, "Hold peaks until clicked",
        "The peaks stay at the highest level so far, e.g. over a whole song, until you click the panel or choose Reset Peaks")));

    add(heading("Appearance"));
    {
        Choices themes;
        for (const int index : kVisualThemeMenuOrder) themes.emplace_back(index, kThemes[index].name);
        SettingRow& theme = add(choice(kKeyTheme, kDefaultTheme, "Theme", std::move(themes), "A color preset for levels, background and grid"));
        theme.write = [](SettingsStore& store, double index) {
            store.setInt(kKeyTheme, static_cast<int>(index));
            applyTheme(store, static_cast<int>(index));
        };
    }
    add(slider(kKeyGridOpacity, kDefaultGridOpacity, "Grid opacity", 0, 100, "%"));
    add(colour(kKeyBarColorLight, kDefaultBarColorLight, "Levels", "Light"));
    add(colour(kKeyBarColorDark, kDefaultBarColorDark, "", "Dark")).sameLine = true;
    add(colour(kKeyBgColorLight, kDefaultBgColorLight, "Background", "Light"));
    add(colour(kKeyBgColorDark, kDefaultBgColorDark, "", "Dark")).sameLine = true;
    add(colour(kKeyGridColorLight, kDefaultGridColorLight, "Grid", "Light"));
    add(colour(kKeyGridColorDark, kDefaultGridColorDark, "", "Dark")).sameLine = true;
    add(readBy(getColorMode, choice(kKeyColorMode, kDefaultColorMode, "Use",
        {{ColorModeSystem, "System"}, {ColorModeLight, "Light mode"}, {ColorModeDark, "Dark mode"}},
        "Which color pair is drawn; System follows foobar2000's light or dark appearance")));
    add(toggle(kKeyGlassBackground, kDefaultGlassBackground, "Glass background", "Translucent blur background instead of a solid color"));
    return rows;
}

JL_COMPONENT_END
