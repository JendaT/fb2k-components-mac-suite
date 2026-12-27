#include "spectrum/SettingsPage.h"
#include "spectrum/SpectrumSettings.h"
#include "spectrum/tests/SettingsRecord.h"
using namespace jl;
using namespace jl::spectrum;
using Kind = SettingRow::Kind;

namespace {
std::string offered(const SettingRow& row) {
    std::string out;
    for (const auto& [value, title] : row.choices) out += (out.empty() ? "" : ";") + title + "=" + std::to_string(value);
    return out;
}
std::string shown(const SettingRow& row, SettingsStore& store) {
    if (row.visible && !row.visible(store)) return "hidden";
    std::string out = !row.enabled || row.enabled(store) ? "on|" : "off|";
    if (row.kind == Kind::Heading || row.kind == Kind::Note) return out + "|";
    out += num::fixed(row.kind == Kind::Integer ? storedSetting(row, store) : settingValue(row, store), 0) + "|";
    return row.kind == Kind::Slider ? out + storedSettingText(row, store) : out;
}
record::Values contents(SettingsStore& store) {
    record::Values out;
    for (const std::string& key : store.keys("foo_jl_spectrum.")) out.emplace_back(key, store.getInt(key, 0));
    return out;
}
const SettingRow& rowOf(const std::vector<SettingRow>& rows, const std::string& id) {
    for (const SettingRow& row : rows) {
        if (row.id == id) return row;
    }
    CHECK(false);
    return rows.front();
}
}

TEST(rowsAsRecorded) {
    static const std::map<Kind, std::string> kinds{{Kind::Heading, "heading"}, {Kind::Note, "note"}, {Kind::Toggle, "toggle"},
        {Kind::Choice, "choice"}, {Kind::Slider, "slider"}, {Kind::Integer, "integer"}, {Kind::Colour, "colour"}};
    const auto recorded = record::load().rows;
    const auto rows = settingsRows();
    CHECK_EQ(rows.size(), recorded.size());
    for (std::size_t i = 0; i < rows.size() && i < recorded.size(); ++i) {
        const SettingRow& row = rows[i];
        const record::Words& r = recorded[i];                      // row n kind label help low high step unit choices
        CHECK_EQ(std::to_string(i), r.at(1));
        CHECK_EQ(kinds.at(row.kind), r.at(2));
        CHECK_EQ(row.label, r.at(3));
        CHECK_EQ(row.help, r.at(4));
        if (row.kind == Kind::Slider || row.kind == Kind::Integer) {
            CHECK_EQ(num::fixed(row.low, 0), r.at(5));
            CHECK_EQ(num::fixed(row.high, 0), r.at(6));
            CHECK_EQ(num::fixed(row.step, 0), r.at(7));
        }
        if (row.kind != Kind::Slider) CHECK_EQ(row.unit, r.at(8));   // a slider's is in its text
        CHECK_EQ(offered(row), r.at(9));
    }
}

TEST(presetsAsRecorded) {
    const auto recorded = record::load().presets;
    const SettingRow row = presetRow();
    CHECK_EQ(presetRow().prompt, recorded.at(1));
    CHECK_EQ(row.help, recorded.at(2));
    CHECK_EQ(offered(row), recorded.at(3));
}

TEST(valuesAsRecorded) {
    const auto rows = settingsRows();
    for (const auto& [given, fields] : record::load().shown) {
        const auto store = record::stored(given);
        for (std::size_t i = 0; i < rows.size(); ++i) {
            const std::string got = shown(rows[i], *store), expected = fields.at("row" + std::to_string(i));
            if (got != expected) std::printf("  %s, given %s\n", rows[i].id.c_str(), record::text(given).c_str());
            CHECK_EQ(got, expected);
        }
        CHECK_EQ(contents(*store).size(), given.size());           // looking writes nothing
    }
}

TEST(changesAsRecorded) {
    const auto rows = settingsRows();
    for (const auto& change : record::load().changes) {
        const auto store = record::stored(change.given);
        const bool preset = change.row == "preset";
        const SettingRow row = preset ? presetRow() : rows.at(static_cast<std::size_t>(num::parseInt(change.row).value()));
        CHECK(changeSetting(row, *store, std::strtod(change.value.c_str(), nullptr)));
        const auto expected = record::stored(change.given);
        for (const auto& [key, value] : change.writes) expected->setInt(key, value);
        const std::string got = record::text(contents(*store)), wanted = record::text(contents(*expected));
        if (got != wanted) std::printf("  row %s to %s\n", change.row.c_str(), change.value.c_str());
        CHECK_EQ(got, wanted);
    }
}

TEST(idsAreUnique) {
    std::map<std::string, int> seen;
    for (const SettingRow& row : settingsRows()) ++seen[row.kind == Kind::Heading ? "heading " + row.id : row.id];
    CHECK_EQ(seen.size(), settingsRows().size());
}

TEST(frequenciesOutOfRangeAreRefused) {
    const auto rows = settingsRows();
    for (const char* key : {kKeyMinHz, kKeyMaxHz}) {
        const SettingRow& row = rowOf(rows, key);
        for (const double v : {-1.0, 5.0, row.low - 1, row.high + 1, 1500.5}) {
            const auto store = makeMemorySettings();
            CHECK(!changeSetting(row, *store, v));
            CHECK(contents(*store).empty());
        }
    }
}

// An emptied field is stored as 0 Hz, and 10 Hz is drawn. As it always was.
TEST(anEmptiedFrequencyIsZero) {
    const auto rows = settingsRows();
    const auto store = makeMemorySettings();
    CHECK(changeSetting(rowOf(rows, kKeyMinHz), *store, 0));
    CHECK_EQ(store->getInt(kKeyMinHz, -1), 0);
    CHECK_EQ(storedSetting(rowOf(rows, kKeyMinHz), *store), 0.0);
    CHECK_EQ(getDisplaySettings(*store).minHz, 10);
}

TEST(presetsLeaveTheWindowSettingsAlone) {
    const auto store = record::stored({{kKeyGlassBackground, 1}, {kKeyColorMode, ColorModeDark}});
    const SettingRow row = presetRow();
    for (const auto& choice : row.choices) CHECK(changeSetting(row, *store, static_cast<double>(choice.first)));
    CHECK_EQ(store->getInt(kKeyGlassBackground, 0), 1);
    CHECK_EQ(store->getInt(kKeyColorMode, 0), std::int64_t{ColorModeDark});
    CHECK(!changeSetting(row, *store, static_cast<double>(row.choices.size())));
}

TEST(numbersAreIntsAsInThePanel) {
    const auto rows = settingsRows();
    const auto store = record::stored({{kKeyGapPercent, 0x80102030}, {kKeyMinHz, 0x80102030}});
    CHECK_EQ(storedSettingText(rowOf(rows, kKeyGapPercent), *store), "-2146426832%");
    CHECK_EQ(settingValue(rowOf(rows, kKeyGapPercent), *store), 0.0);
    CHECK_EQ(storedSetting(rowOf(rows, kKeyMinHz), *store), -2146426832.0);
    CHECK_EQ(getViewSettings(*store).gapPercent, -2146426832);
}

TEST(heldPeaksNeitherHoldNorFall) {
    const auto rows = settingsRows();
    const auto note = [&](const char* key, const record::Values& given) {
        const SettingRow& row = rowOf(rows, key);
        const auto store = record::stored(given);
        return row.enabled(*store) ? "" : storedSettingText(row, *store);
    };
    for (const char* key : {kKeyPeakFallDbPerSec, kKeyPeakHoldMs}) {
        CHECK_EQ(note(key, {}), "");
        CHECK_EQ(note(key, {{kKeyPeakHoldForever, 1}}), "Held until clicked");
        CHECK_EQ(note(key, {{kKeyPeakHoldForever, 1}, {kKeyPeakHold, 0}}), "Show peaks is off");
    }
    CHECK(!rowOf(rows, kKeyPeakHoldForever).enabled(*record::stored({{kKeyPeakHold, 0}})));
}

TEST(ledBarsHaveAnAfterglowForAShadow) {
    const auto rows = settingsRows();
    const auto leds = record::stored({{kKeyDrawMode, DrawModeBars}, {kKeyLedSegments, 1}, {kKeyLedGlowMs, 300}});
    CHECK(rowOf(rows, kKeyLedGlowMs).visible(*leds));
    CHECK_EQ(settingValue(rowOf(rows, kKeyLedGlowMs), *leds), 500.0);
    CHECK(!rowOf(rows, kKeyShadowFill).enabled(*leds));
    CHECK_EQ(storedSettingText(rowOf(rows, kKeyShadowFallSpeed), *leds), "LED bars use Afterglow");
    leds->setInt(kKeyDrawMode, DrawModeCurve);                     // the option stays, for Bars
    CHECK(!rowOf(rows, kKeyLedSegments).visible(*leds));
    CHECK(!rowOf(rows, kKeyLedGlowMs).visible(*leds));
    leds->setInt(kKeyCurveStyle, CurveStyleLine);
    CHECK(rowOf(rows, kKeyShadowFill).enabled(*leds));
}

// Each starts from the defaults, so nothing of the one before stays.
TEST(aPresetLeavesNothingOfAnother) {
    const SettingRow row = presetRow();
    for (const auto& before : row.choices) {
        for (const auto& after : row.choices) {
            const auto once = makeMemorySettings(), twice = makeMemorySettings();
            changeSetting(row, *twice, static_cast<double>(before.first));
            changeSetting(row, *twice, static_cast<double>(after.first));
            changeSetting(row, *once, static_cast<double>(after.first));
            CHECK_EQ(record::text(contents(*twice)), record::text(contents(*once)));
        }
    }
}
