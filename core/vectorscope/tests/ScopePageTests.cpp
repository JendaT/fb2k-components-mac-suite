#include "common/tests/Check.h"
#include "vectorscope/ScopePage.h"
#include "vectorscope/ScopeThemes.h"
#include <set>

using namespace jl;
using namespace jl::vectorscope;

namespace {
using Kind = SettingRow::Kind;
constexpr std::int64_t kHuge = (std::int64_t{1} << 32) + 5;

struct Page {
    std::vector<SettingRow> rows = scopePage();
    std::unique_ptr<SettingsStore> store = makeMemorySettings();

    const SettingRow& row(const std::string& id) const {
        for (const SettingRow& r : rows) if (r.id == id) return r;
        CHECK(false);
        return rows.front();
    }
    std::string shown(const std::string& id, std::int64_t stored) { store->setInt(id, stored); return settingText(row(id), *store); }
    double value(const std::string& id) { return settingValue(row(id), *store); }
    bool change(const std::string& id, double v) { return changeSetting(row(id), *store, v); }
    bool enabled(const std::string& id) const { const auto& rule = row(id).enabled; return !rule || rule(*store); }
};
}

TEST(everySettingHasOneRow) {
    Page page;
    std::set<std::string> ids, keys;
    for (const SettingRow& r : page.rows) {
        CHECK(ids.insert(r.id).second);
        CHECK(!r.label.empty());
        if (!r.key.empty()) CHECK(keys.insert(r.key).second);
    }
    CHECK_EQ(page.rows.size(), 39);
    CHECK_EQ(keys.size(), 33);
    // An untouched page shows what an empty store gives.
    CHECK_EQ(page.value(kKeyMeterPosition), 4);
    CHECK_EQ(page.value(kKeyLowHz), 160);
    CHECK_EQ(page.value(kKeysDark.trace), 0xFFE6EDF2);
    CHECK_EQ(settingText(page.row(kKeyPersistenceMs), *page.store), "101ms");
    CHECK_EQ(settingText(page.row(kKeyRangeHoldMs), *page.store), "0.2s");
    CHECK(page.store->keys("foo_jl_vectorscope.").empty());
}

TEST(storedValuesOutOfRange) {
    Page page;
    CHECK_EQ(page.shown(kKeyBrightness, -1), "0%");
    CHECK_EQ(page.shown(kKeyBrightness, kHuge), "100%");
    CHECK_EQ(page.shown(kKeyGainDb, 37), "+36dB");
    CHECK_EQ(page.shown(kKeyBarThickness, 0), "4pt");
    CHECK_EQ(page.shown(kKeyRangeHoldMs, -1), "Off");
    CHECK_EQ(page.shown(kKeyRangeHoldMs, 250), "0.2s");
    CHECK_EQ(page.value(kKeyRangeHoldMs), 250);
    for (const std::int64_t position : {std::int64_t{-1}, std::int64_t{5}, kHuge}) {
        page.store->setInt(kKeyMeterPosition, position);
        CHECK_EQ(page.value(kKeyMeterPosition), 0);                // the panel's layout has its own idea of these
    }
}

TEST(dotSizeGoesByHalfPoints) {
    Page page;
    CHECK_EQ(page.shown(kKeyDotSize, 9), "Auto");
    CHECK_EQ(page.value(kKeyDotSize), 1);
    CHECK_EQ(page.shown(kKeyDotSize, 10), "1.0pt");
    CHECK_EQ(page.shown(kKeyDotSize, 23), "2.3pt");
    CHECK_NEAR(page.value(kKeyDotSize), 4.6, 1e-12);
    CHECK_EQ(page.shown(kKeyDotSize, kHuge), "8.0pt");
    CHECK(page.change(kKeyDotSize, 1.99));
    CHECK_EQ(page.store->getInt(kKeyDotSize, -1), 0);
    CHECK(page.change(kKeyDotSize, 2));
    CHECK_EQ(page.store->getInt(kKeyDotSize, -1), 10);
    CHECK(page.change(kKeyDotSize, 16));
    CHECK_EQ(page.store->getInt(kKeyDotSize, -1), 80);
}

TEST(slidersCutToWholeSteps) {
    Page page;
    CHECK(page.change(kKeyPersistenceMs, 1010.99));
    CHECK_EQ(page.store->getInt(kKeyPersistenceMs, -1), 1010);
    CHECK(page.change(kKeyRangeHoldMs, 1199));
    CHECK_EQ(page.store->getInt(kKeyRangeHoldMs, -1), 1100);
    CHECK(page.change(kKeyRangeHoldMs, 99.9));
    CHECK_EQ(page.store->getInt(kKeyRangeHoldMs, -1), 0);
}

// Known fault: an emptied field is stored as 0, which everything then reads as the lowest value.
TEST(crossovers) {
    Page page;
    CHECK(!page.change(kKeyLowHz, 39));
    CHECK(!page.change(kKeyLowHz, 1001));
    CHECK(!page.change(kKeyLowHz, 0));                             // typed, not emptied
    CHECK(!page.change(kKeyHighHz, 0));
    CHECK(!page.change(kKeyHighHz, 999));
    CHECK(!page.change(kKeyHighHz, 2000.5));
    CHECK(page.store->keys("foo_jl_vectorscope.").empty());
    CHECK(page.change(kKeyLowHz, 40));
    CHECK(page.change(kKeyHighHz, 12000));
    storeEmptied(page.row(kKeyLowHz), *page.store);
    CHECK_EQ(page.store->getInt(kKeyLowHz, -1), 0);
    CHECK_EQ(page.value(kKeyLowHz), 40);
    storeEmptied(page.row(kKeyHighHz), *page.store);
    CHECK_EQ(page.store->getInt(kKeyHighHz, -1), 0);
    CHECK_EQ(page.value(kKeyHighHz), 1000);
    int pairs = 0;
    for (const SettingRow& a : page.rows)
        for (const SettingRow& b : page.rows) pairs += storedTogether(a, b);
    CHECK_EQ(pairs, 4);
    CHECK(storedTogether(page.row(kKeyLowHz), page.row(kKeyHighHz)));
    CHECK(page.row(kKeyHighHz).sameLine && !page.row(kKeyLowHz).sameLine);
}

TEST(rowsWithoutEffectAreDisabled) {
    const std::vector<std::string> meterRows{kKeyCorrelationMode, kKeyMeterPosition, kKeyBarThickness, kKeyIntegrationMs, kKeyRangeHoldMs};
    for (int bits = 0; bits < 32; ++bits) {
        const bool dots = bits & 1, autoGain = bits & 2, bandTrace = bits & 4, meter = bits & 8, bandMeters = bits & 16;
        Page page;
        CHECK(page.change(kKeyDrawMode, dots));
        CHECK(page.change(kKeyAutoGain, autoGain));
        CHECK(page.change(kKeyTraceColorMode, bandTrace));
        CHECK(page.change(kKeyShowCorrelation, meter));
        CHECK(page.change(kKeyCorrelationMode, bandMeters));
        std::set<std::string> disabled;
        const auto off = [&](const std::string& id, bool enabled) { if (!enabled) disabled.insert(id); };
        off(kKeyDotSize, dots);
        off(kKeyGainDb, !autoGain);
        for (const std::string& id : meterRows) off(id, meter);
        for (const char* id : {kKeyLowHz, kKeyHighHz}) off(id, bandTrace || (meter && bandMeters));
        for (const ColourKeys* k : {&kKeysLight, &kKeysDark}) for (const char* id : k->bands) off(id, bandTrace);
        for (const SettingRow& r : page.rows) CHECK_EQ(page.enabled(r.id), !disabled.contains(r.id));
    }
}

TEST(themeRow) {
    Page page;
    CHECK_EQ(page.value("theme"), 13);
    CHECK(page.change("theme", 0));                                // Custom changes nothing
    CHECK(page.store->keys("foo_jl_vectorscope.").empty());
    CHECK_EQ(page.value("theme"), 13);
    CHECK(page.change("theme", 4));
    CHECK_EQ(page.value("theme"), 4);
    CHECK_EQ(page.value(kKeysDark.trace), kThemes[4].dark.trace);
    CHECK(page.change(kKeysDark.trace, 0x80112233));
    CHECK_EQ(page.store->getInt(kKeysDark.trace, 0), 0x80112233);
    CHECK_EQ(page.value("theme"), 0);
    CHECK(!page.change("theme", 15));
}

TEST(whatIsShownAgain) {
    const Page page;
    const SettingRow& theme = page.row("theme");
    for (const SettingRow& r : page.rows) {
        CHECK_EQ(showsAgain(r, theme), r.kind == Kind::Colour || r.id == "theme");
        CHECK_EQ(showsAgain(r, page.row(kKeysLight.grid)), r.id == "theme");
        CHECK(!showsAgain(r, page.row(kKeyColorMode)));
    }
}
