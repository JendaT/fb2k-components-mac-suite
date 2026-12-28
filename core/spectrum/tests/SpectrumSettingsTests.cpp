#include "spectrum/SpectrumSettings.h"
#include "spectrum/SpectrumThemes.h"
#include "spectrum/tests/SettingsRecord.h"
using namespace jl;
using namespace jl::spectrum;

namespace {
// The last bits of what is worked out differ between processors.
bool same(double a, double b) { return std::fabs(a - b) <= 1e-6 * std::fabs(b); }

void check(const record::Fields& expected, const char* name, double value) {
    const double recorded = std::strtod(expected.at(name).c_str(), nullptr);
    if (!same(value, recorded)) std::printf("  %s\n", name);
    CHECK(same(value, recorded));
}
}

TEST(asRecorded) {
    for (const auto& [given, f] : record::load().shown) {
        const auto store = record::stored(given);
        const int before = test::failures;

        const DisplaySettings d = getDisplaySettings(*store);
        check(f, "fixedScale", d.fixedScale);
        check(f, "displayMinHz", d.minHz);
        check(f, "displayMaxHz", d.maxHz);
        check(f, "displayBars", d.barCount);
        check(f, "autoBars", d.autoBars);

        const EngineSettings e = getEngineSettings(*store, 777);
        check(f, "analysis", e.analysis);
        check(f, "bandFraction", e.bandFraction);
        check(f, "drawMode", e.drawMode);
        check(f, "barCount", e.barCount);
        check(f, "fftSize", e.fftSize);
        check(f, "window", e.window);
        check(f, "minHz", e.minHz);
        check(f, "maxHz", e.maxHz);
        check(f, "smoothing", e.smoothing);
        check(f, "smoothingMode", e.smoothingMode);
        check(f, "rmsMs", e.rmsMs);
        check(f, "stereoMode", e.stereoMode);
        check(f, "octaveFraction", e.octaveFraction);
        check(f, "slope", static_cast<double>(e.slopeDbPerOct));
        check(f, "freqScale", e.freqScale);
        check(f, "peakHold", e.peakHold);
        check(f, "topDb", static_cast<double>(e.topDb));
        check(f, "rangeDb", static_cast<double>(e.rangeDb));
        check(f, "shadowFall", static_cast<double>(e.shadowFall));
        check(f, "peakFall", static_cast<double>(e.peakFall));
        check(f, "peakHoldSec", static_cast<double>(e.peakHoldSec));

        const ViewSettings v = getViewSettings(*store);
        check(f, "analysis", v.display.analysis);
        check(f, "drawMode", v.display.drawMode);
        check(f, "freqScale", v.display.freqScale);
        check(f, "autoBars", v.display.autoBars);
        check(f, "peakHold", v.peakHold);
        check(f, "topDb", v.topDb);
        check(f, "rangeDb", v.rangeDb);
        check(f, "barStyle", v.barStyle);
        check(f, "curveStyle", v.curveStyle);
        check(f, "brightness", v.colorBarBrightness);
        check(f, "vertical", v.vertical);
        check(f, "gap", v.gapPercent);
        check(f, "axisMinHz", v.display.axisMinHz);
        check(f, "axisMaxHz", v.display.axisMaxHz);
        check(f, "nyquistCap", v.display.nyquistCap);
        std::string bands;
        for (const auto& band : v.display.bands) bands += (bands.empty() ? "" : ",") + band.label;
        CHECK_EQ(bands, f.at("bands"));
        check(f, "shadowFill", v.shadowFill);
        check(f, "dbGuides", v.showDbGuides);
        check(f, "freqAxis", v.showFreqAxis);
        check(f, "legend", v.showLegend);
        check(f, "gridOpacity", v.gridOpacity);
        check(f, "glass", v.glass);
        check(f, "colorMode", v.colorMode);
        check(f, "barLight", v.barColorLight);
        check(f, "bgLight", v.bgColorLight);
        check(f, "gridLight", v.gridColorLight);
        check(f, "barDark", v.barColorDark);
        check(f, "bgDark", v.bgColorDark);
        check(f, "gridDark", v.gridColorDark);
        if (test::failures != before) std::printf("  given %s\n", record::text(given).c_str());
    }
}

// Version 0.3.0 kept both under other keys. Read each time and never written back, so that an unset key follows a new
// default, and a downgrade finds what it had.
TEST(oldKeysAreReadAndLeftAlone) {
    const auto store = record::stored({{kKeySmoothingMode, SmoothingRms}, {kKeyPeakFallSpeed, 30}});
    CHECK_EQ(getRmsMs(*store), 120);
    store->setInt(kKeySmoothing, 40);
    CHECK_EQ(getRmsMs(*store), 80);
    const int fall = getPeakFallDbPerSec(*store);
    CHECK(fall != kDefaultPeakFallDbPerSec);
    getEngineSettings(*store, 100);
    getViewSettings(*store);
    CHECK_EQ(store->keys("foo_jl_spectrum.").size(), 3);
    CHECK_EQ(store->presence(kKeyRmsMs), SettingsStore::Presence::Absent);
    CHECK_EQ(store->presence(kKeyPeakFallDbPerSec), SettingsStore::Presence::Absent);

    store->setInt(kKeyRmsMs, 200);
    store->setInt(kKeyPeakFallDbPerSec, fall + 1);
    CHECK_EQ(getRmsMs(*store), 200);
    CHECK_EQ(getPeakFallDbPerSec(*store), fall + 1);
    store->setInt(kKeyPeakFallDbPerSec, -1);
    store->setInt(kKeyPeakFallSpeed, INT64_MAX);
    CHECK_EQ(getPeakFallDbPerSec(*store), kMaxPeakFallDbPerSec);
}

TEST(theReleaseOfPeakSmoothing) {
    const auto store = record::stored({{kKeySmoothingMode, SmoothingPeak}, {kKeyRangeDb, 60}, {kKeyShadowFallSpeed, 100}});
    CHECK_NEAR(static_cast<double>(getEngineSettings(*store, 100).releaseFall), 20.0 / 60 / 60, 1e-7);
    // The shadow trails the bars even at its fastest.
    CHECK_NEAR(static_cast<double>(getEngineSettings(*store, 100).shadowFall), 0.9 * 20 / 60 / 60, 1e-7);
    store->setInt(kKeyReleaseDbPerSec, 1);
    CHECK_EQ(getReleaseDbPerSec(*store), kMinReleaseDbPerSec);
    store->setInt(kKeyReleaseDbPerSec, INT64_MAX);
    CHECK_EQ(getReleaseDbPerSec(*store), kMaxReleaseDbPerSec);
    for (const int unknown : {-1, 3}) {
        store->setInt(kKeySmoothingMode, unknown);
        CHECK_EQ(getSmoothingMode(*store), SmoothingAttackDecay);
    }
}

TEST(rangesOffered) {
    for (const int range : {50, 60, 80, 90, 120}) CHECK_EQ(getRangeDb(*record::stored({{kKeyRangeDb, range}})), range);
    for (const int range : {0, 40, 70, 121}) CHECK_EQ(getRangeDb(*record::stored({{kKeyRangeDb, range}})), kDefaultRangeDb);
}

TEST(unknownChannelsAreMono) {
    for (const std::int64_t mode : {-1LL, 0LL, 5LL, 4294967298LL}) CHECK_EQ(getStereoMode(*record::stored({{kKeyStereoMode, mode}})), StereoMono);
    for (const int mode : {StereoMidSide, StereoLeft, StereoRight, StereoLouder}) CHECK_EQ(getStereoMode(*record::stored({{kKeyStereoMode, mode}})), mode);
}

// The filter bank's bands have their own width, and bars show every bin.
TEST(curveDetailIsForTheFftCurveOnly) {
    const auto fraction = [](int analysis, int drawMode) {
        const auto store = record::stored(
            {{kKeyAnalysis, analysis}, {kKeyDrawMode, drawMode}, {kKeyCurveOctaveFraction, 6}});
        return getEngineSettings(*store, 100).octaveFraction;
    };
    CHECK_EQ(fraction(AnalysisFft, DrawModeCurve), 6);
    CHECK_EQ(fraction(AnalysisFilterBank, DrawModeCurve), 0);
    CHECK_EQ(fraction(AnalysisFft, DrawModeBars), 0);
    CHECK_EQ(fraction(AnalysisFilterBank, DrawModeBars), 0);
}

TEST(themesStoreTheirColours) {
    for (int i = 1; i < kVisualThemeCount; ++i) {
        const auto store = makeMemorySettings();
        applyTheme(*store, i);
        const ViewSettings v = getViewSettings(*store);
        const auto& t = kThemes[i];
        CHECK(v.barColorLight == t.light[0] && v.bgColorLight == t.light[1] && v.gridColorLight == t.light[2]);
        CHECK(v.barColorDark == t.dark[0] && v.bgColorDark == t.dark[1] && v.gridColorDark == t.dark[2]);
        CHECK_EQ(store->getInt(kKeyBarColorLight, 0), std::int64_t{t.light[0]});   // positive, above 2^31
    }
    for (const int none : {-1, 0, kVisualThemeCount}) {
        const auto store = makeMemorySettings();
        applyTheme(*store, none);
        CHECK(store->keys("foo_jl_spectrum.").empty());
    }
    // A new panel looks like its theme.
    const auto& t = kThemes[kDefaultTheme];
    CHECK_EQ(kDefaultBarColorLight, t.light[0]);
    CHECK_EQ(kDefaultBgColorLight, t.light[1]);
    CHECK_EQ(kDefaultGridColorLight, t.light[2]);
    CHECK_EQ(kDefaultBarColorDark, t.dark[0]);
    CHECK_EQ(kDefaultBgColorDark, t.dark[1]);
    CHECK_EQ(kDefaultGridColorDark, t.dark[2]);
}

TEST(themeMenuNamesEachThemeOnce) {
    std::vector<int> seen(kVisualThemeCount);
    for (const int i : kVisualThemeMenuOrder) ++seen.at(static_cast<std::size_t>(i));
    for (const int n : seen) CHECK_EQ(n, 1);
}
