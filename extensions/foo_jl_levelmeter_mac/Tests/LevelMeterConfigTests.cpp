//
//  LevelMeterConfigTests.cpp
//  foo_jl_levelmeter_mac
//
//  What each stored setting does to the engine's and the renderer's
//  settings: keys, defaults, limits and fallbacks, against the table in
//  fixtures/settings.txt. JL_RECORD=1 in the environment writes the table
//  anew, after a change that is meant.
//

#include "common/tests/Check.h"
#include "../src/Core/LevelMeterConfig.h"
#include "levelmeter/tests/RecordingStore.h"

#include <cstdio>
#include <cstdlib>
#include <iterator>
#include <map>
#include <string>
#include <utility>
#include <vector>

using namespace levelmeter_config;

namespace {

using Fields = std::vector<std::pair<std::string, std::string>>;

std::string number(double v) {
    char b[40];
    std::snprintf(b, sizeof b, "%.17g", v);
    return b;
}
std::string colour(uint32_t c) {
    char b[16];
    std::snprintf(b, sizeof b, "%08X", (unsigned)c);
    return b;
}

jl::levelmeter::RecordingStore store;
void put(const std::string &key, int64_t value) { store.values[kConfigPrefix + key] = value; }

// Everything that the loaders make of the store.
Fields loaded() {
    Fields f;
    auto add = [&](const std::string &name, double v) { f.emplace_back(name, number(v)); };
    const EngineSettings e = loadEngineSettings(store);
    add("engine.rmsWindowSeconds", e.rmsWindowSeconds);
    add("engine.rmsSineReadsPeak", e.rmsSineReadsPeak);
    add("engine.peakFallDbPerSecond", e.peakFallDbPerSecond);
    add("engine.peakHoldSeconds", e.peakHoldSeconds);
    add("engine.peakHoldForever", e.peakHoldForever);
    add("engine.truePeak", e.truePeak);
    add("engine.needle", (int)e.needle);
    add("engine.referenceDbfs", e.referenceDbfs);
    add("engine.correlationSeconds", e.correlationSeconds);
    add("engine.clipDbfs", e.clipDbfs);
    for (bool dark : { false, true }) {
        const DisplaySettings d = loadDisplaySettings(store, dark);
        const Palette &p = d.palette;
        const std::string at = dark ? "dark." : "light.";
        const uint32_t colours[] = { p.background, p.text, p.safe, p.warn, p.over, p.loudness };
        for (int i = 0; i < kColorCount; ++i) f.emplace_back(at + kColorNames[i], colour(colours[i]));
        add(at + "isDark", p.dark);
        if (dark) continue;   // the rest is the same in both
        add("style", (int)d.style);
        add("orientation", (int)d.orientation);
        add("barMode", (int)d.barMode);
        add("scale", (int)d.scale);
        add("spacing", (int)d.spacing);
        add("floorDb", d.floorDb);
        add("segments", d.segments);
        add("textScale", d.textScale);
        add("showReadouts", d.showReadouts);
        add("showLoudness", d.showLoudness);
        add("showCorrelation", d.showCorrelation);
        add("showBalance", d.showBalance);
        add("truePeak", d.truePeak);
        add("loudnessTarget", d.loudnessTarget);
        add("warnDb", d.warnDb);
        add("overDb", d.overDb);
        add("face", (int)d.face);
        add("needleLayout", (int)d.needleLayout);
        add("needle", (int)d.needle);
        add("referenceDbfs", d.referenceDbfs);
        add("peakLed", d.peakLed);
        add("peakLedDbfs", d.peakLedDbfs);
    }
    add("colorMode", getColorMode(store));
    add("textSize", getTextSize(store));
    // No loader reads these two; the controller and the preferences page ask for them so.
    add("resetOnTrack", getConfigBool(store, kKeyResetOnTrack, kDefaultResetOnTrack));
    add("resetPeaksOnTrack", getConfigBool(store, kKeyResetPeaksOnTrack, kDefaultResetPeaksOnTrack));
    return f;
}

// The fields that are not as with an empty store.
std::string changes(const Fields &base) {
    std::string out;
    const Fields now = loaded();
    for (size_t i = 0; i < now.size(); ++i) {
        if (now[i].second != base[i].second) out += " " + now[i].first + "=" + now[i].second;
    }
    return out.empty() ? " nothing" : out;
}

std::vector<std::string> allKeys() {
    std::vector<std::string> keys = {
        kKeyStyle, kKeyOrientation, kKeyBarMode, kKeyScale, kKeySpacing, kKeyFloorDb, kKeySegments, kKeyTextSize,
        kKeyShowReadouts, kKeyShowLoudness, kKeyShowCorrelation, kKeyShowBalance, kKeyShowStereoLegacy, kKeyTruePeak,
        kKeyWarnDb, kKeyOverDb, kKeyRmsMs, kKeyRmsSinePeak, kKeyPeakFallTenths, kKeyPeakHoldMs, kKeyHoldForever,
        kKeyTargetLufs, kKeyResetOnTrack, kKeyResetPeaksOnTrack, kKeyFace, kKeyNeedleLayout, kKeyNeedle,
        kKeyReferenceDb, kKeyPeakLed, kKeyPeakLedDb, kKeyGlass, kKeyTheme, kKeyColorMode };
    for (int i = 0; i < kColorCount; ++i) { keys.push_back(kKeyColorLight[i]); keys.push_back(kKeyColorDark[i]); }
    return keys;
}

std::string table() {
    std::string out;
    auto line = [&](const std::string &s) { out += s + "\n"; };
    store.values.clear();

    line("[defaults]");
    store.reads.clear();
    const Fields base = loaded();
    const std::vector<std::string> reads = store.reads;
    for (const auto &[name, value] : base) line(name + "=" + value);

    // The loaders ask in a fixed order; a key asked for again is left out.
    line("[keys asked for, with their defaults]");
    std::map<std::string, bool> seen;
    for (const std::string &r : reads) if (!std::exchange(seen[r], true)) line(r);

    line("[one key set]");
    const int64_t values[] = {
        INT64_MIN, -4294967296, -2147483649, -100000, -121, -120, -119, -41, -40, -39, -25, -24, -23, -21, -20, -19,
        -7, -6, -5, -2, -1, 0, 1, 2, 3, 4, 8, 9, 10, 11, 12, 13, 14, 15, 29, 30, 31, 49, 50, 51, 599, 600, 601,
        2999, 3000, 3001, 4999, 5000, 5001, 2147483648, 4278190335, 4294967296, 4294967297, INT64_MAX };
    for (const std::string &key : allKeys()) {
        std::string outcome, first, last;
        auto flush = [&] {
            if (!outcome.empty()) line(key + " " + (first == last ? first : first + ".." + last) + ":" + outcome);
        };
        for (int64_t v : values) {
            store.values.clear();
            put(key, v);
            const std::string now = changes(base);
            if (now != outcome) { flush(); outcome = now; first = std::to_string(v); }
            last = std::to_string(v);
        }
        flush();
    }

    line("[several keys set]");
    using Setting = std::pair<const char *, int64_t>;
    const std::vector<std::vector<Setting>> cases = {
        { { kKeyShowStereoLegacy, 0 }, { kKeyShowCorrelation, 1 } },
        { { kKeyShowStereoLegacy, 0 }, { kKeyShowBalance, 1 } },
        { { kKeyShowStereoLegacy, 1 }, { kKeyShowCorrelation, 0 } },
        { { kKeyShowStereoLegacy, 1 }, { kKeyShowBalance, 0 } },
        { { kKeyWarnDb, -6 }, { kKeyOverDb, -20 } },
        { { kKeyWarnDb, -20 }, { kKeyOverDb, -6 } },
        { { kKeyWarnDb, 5 }, { kKeyOverDb, -50 } },
        { { kKeyGlass, 1 }, { kKeyColorLight[0], 0xFF102030 }, { kKeyColorDark[0], 0xFF405060 } },
    };
    for (const auto &c : cases) {
        store.values.clear();
        std::string name;
        for (const Setting &s : c) {
            put(s.first, s.second);
            name += (name.empty() ? "" : " ") + std::string(s.first) + "=" + std::to_string(s.second);
        }
        line(name + ":" + changes(base));
    }

    line("[themes, in menu order]");
    for (int index : kMeterThemeMenuOrder) {
        store.values.clear();
        applyThemeToConfig(store, index);
        std::string text = std::to_string(index) + " " + kMeterThemes[index].name + ":";
        for (const auto &[key, value] : store.values) text += " " + key + "=" + std::to_string(value);
        line(text);
    }

    line("[choices]");
    auto list = [&](const char *name, const auto &choices) {
        std::string text = name;
        for (int c : choices) text += " " + std::to_string(c);
        line(text);
    };
    list("floor", kFloorChoices);
    list("text size", kTextSizes);
    list("target", kTargetChoices);
    store.values.clear();
    return out;
}

const char *kTablePath = JL_FIXTURES "/settings.txt";

std::vector<std::string> linesOf(const std::string &text) {
    std::vector<std::string> out;
    size_t at = 0;
    while (at < text.size()) {
        const size_t end = std::min(text.find('\n', at), text.size());
        out.push_back(text.substr(at, end - at));
        at = end + 1;
    }
    return out;
}

} // namespace

TEST(table) {
    const std::string now = table();
    if (std::getenv("JL_RECORD")) {
        FILE *f = std::fopen(kTablePath, "wb");
        CHECK(f != nullptr);
        if (!f) return;
        CHECK_EQ(std::fwrite(now.data(), 1, now.size(), f), now.size());
        CHECK_EQ(std::fclose(f), 0);
        return;
    }
    std::string recorded;
    FILE *f = std::fopen(kTablePath, "rb");
    CHECK(f != nullptr);
    if (!f) return;
    char buffer[4096];
    for (size_t n; (n = std::fread(buffer, 1, sizeof buffer, f)) > 0;) recorded.append(buffer, n);
    std::fclose(f);

    const std::vector<std::string> a = linesOf(now), b = linesOf(recorded);
    CHECK_EQ(a.size(), b.size());
    for (size_t i = 0; i < std::min(a.size(), b.size()); ++i) CHECK_EQ(a[i], b[i]);
}

TEST(theme_outside_the_list_changes_nothing) {
    store.values.clear();
    for (int index : { -1, 0, kMeterThemeCount }) applyThemeToConfig(store, index);
    CHECK(store.values.empty());
}

TEST(booleans_are_stored_as_0_and_1) {
    store.values.clear();
    setConfigBool(store, kKeyGlass, true);
    setConfigBool(store, kKeySegments, false);
    CHECK_EQ(store.values.size(), 2u);
    CHECK_EQ(store.values["foo_jl_levelmeter.glass_background"], 1);
    CHECK_EQ(store.values["foo_jl_levelmeter.segments"], 0);
}

TEST(without_a_store_the_defaults_hold) {
    store.values.clear();
    const Fields base = loaded();
    put(kKeyStyle, 1);
    store.unavailable = true;
    const Fields now = loaded();
    setConfigInt(store, kKeyScale, 2);
    store.unavailable = false;
    CHECK(now == base);
    CHECK_EQ(store.values.size(), 1u);
}
