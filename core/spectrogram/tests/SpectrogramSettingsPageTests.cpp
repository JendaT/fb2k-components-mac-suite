#define _CRT_SECURE_NO_WARNINGS   // getenv in Recorded.h
//
//  SpectrogramSettingsPageTests.cpp
//
//  What each control of the preferences page shows for several stored settings,
//  against the recorded text (fixtures/page.txt), and what a change stores.
//

#include "spectrogram/SpectrogramSettingsPage.h"
#include "spectrogram/SpectrogramThemes.h"
#include "spectrogram/tests/Recorded.h"
#include <algorithm>
#include <cmath>

using namespace jl;
using namespace jl::spectrogram;
using Kind = SettingRow::Kind;

namespace {
const std::vector<SettingRow> page = settingsPage();

const SettingRow& row(const std::string& id) {
    for (const SettingRow& r : page) if (r.id == id) return r;
    std::abort();
}

std::unique_ptr<SettingsStore> storeWith(const std::vector<std::pair<const char*, std::int64_t>>& settings) {
    auto store = makeMemorySettings();
    for (const auto& [key, value] : settings) store->setInt(std::string("foo_jl_spectrogram.") + key, value);
    return store;
}

std::string shownPage(SettingsStore& store) {
    std::string out;
    for (const SettingRow& r : page) {
        char colour[20];
        switch (r.kind) {
            case Kind::Choice:
            case Kind::Integer: out += " \"" + shownText(r, store) + "\""; break;
            case Kind::Slider: out += " \"" + shownText(r, store) + "\" " + std::to_string(static_cast<int>(settingValue(r, store))); break;
            case Kind::Toggle: out += shownNumber(r, store) != 0 ? " on" : " off"; break;
            case Kind::Colour:
                std::snprintf(colour, sizeof colour, " %08X", static_cast<unsigned>(shownNumber(r, store)));
                out += colour;
                break;
            default: break;
        }
    }
    return out;
}

// All that is stored, without the prefix.
std::string storedIn(SettingsStore& store) {
    std::string out;
    for (const std::string& key : store.keys("foo_jl_spectrogram."))
        out += key.substr(key.find('.') + 1) + "=" + std::to_string(store.getInt(key, 0)) + " ";
    return out;
}
std::string storedBy(const char* id, double value) {
    const auto store = makeMemorySettings();
    return changeSetting(row(id), *store, value) ? storedIn(*store) : "refused";
}
}

TEST(valuesAreTheRecordedOnes) {
    const std::vector<std::vector<std::pair<const char*, std::int64_t>>> states = {
        {},
        {{"analysis_mode", 0}, {"fft_size", 16384}, {"window", 1}, {"channel", 3}, {"freq_scale", 2}, {"min_hz", 55}, {"max_hz", 12345},
         {"colormap", 12}, {"grid_opacity", 73}, {"top_db", -11}, {"range_db", 95}, {"slope_tenths", 45}, {"scroll_speed", 30},
         {"orientation", 0}, {"reverse_scroll", 1}, {"full_screen_orientation", 1}, {"show_freq_axis", 0}, {"show_legend", 0},
         {"freq_font_size", 8}, {"db_font_size", 16}, {"color_mode", 2}, {"custom_color_mid", 0xFF123456}, {"bg_color_light", 0x80FEDCBA},
         {"grid_color_dark", 0xFF00FF00}},
        // What no control offers
        {{"analysis_mode", 7}, {"fft_size", 3000}, {"window", 2}, {"channel", -1}, {"freq_scale", 3}, {"min_hz", 5}, {"max_hz", 200000},
         {"colormap", 23}, {"grid_opacity", 150}, {"top_db", -60}, {"range_db", 20}, {"slope_tenths", 10}, {"scroll_speed", 100},
         {"orientation", 2}, {"reverse_scroll", 5}, {"full_screen_orientation", 9}, {"show_freq_axis", -1}, {"freq_font_size", 7},
         {"db_font_size", 17}, {"color_mode", 3}},
        {{"colormap", -1}, {"top_db", 6}, {"range_db", 200}, {"grid_opacity", -4}, {"analysis_mode", 1}, {"fft_size", 4294969344}},
    };
    std::string text;
    for (std::size_t i = 0; i < states.size(); ++i) {
        const auto store = storeWith(states[i]);
        const std::string before = storedIn(*store);
        text += std::to_string(i) + ":" + shownPage(*store) + "\n";
        CHECK_EQ(storedIn(*store), before);   // looking stores nothing
    }
    checkRecorded(JL_FIXTURES "/page.txt", text);
}

TEST(everyChoiceIsStoredAsItsNumber) {
    for (const SettingRow& r : page) {
        if (r.kind != Kind::Choice) continue;
        for (const auto& [number, name] : r.choices) {
            const auto store = makeMemorySettings();
            CHECK(changeSetting(r, *store, static_cast<double>(number)));
            CHECK_EQ(store->getInt("foo_jl_spectrogram." + r.id, -100), number);
            CHECK_EQ(shownText(r, *store), name);
        }
    }
    CHECK_EQ(storedBy("fft_size", 3000), "refused");
    CHECK_EQ(storedBy("full_screen_orientation", -1), "full_screen_orientation=-1 ");
}

TEST(slidersCutToWholeNumbers) {
    CHECK_EQ(storedBy("grid_opacity", 8.6), "grid_opacity=8 ");
    CHECK_EQ(storedBy("grid_opacity", 99.5), "grid_opacity=99 ");
    CHECK_EQ(storedBy("top_db", -32.6), "top_db=-32 ");
    CHECK_EQ(storedBy("top_db", -0.5), "top_db=0 ");
    CHECK_EQ(storedBy("range_db", 139.5), "range_db=139 ");
    CHECK_EQ(storedBy("show_legend", 0), "show_legend=0 ");
}

TEST(theFrequencyRange) {
    const auto set = [](int low, int high) {
        const auto store = makeMemorySettings();
        const int stored = setFrequencyRange(*store, low, high);
        return storedIn(*store) + std::to_string(stored);
    };
    CHECK_EQ(set(30, 18000), "max_hz=18000 min_hz=30 18000");
    CHECK_EQ(set(2000, 1000), "max_hz=2100 min_hz=2000 2100");
    CHECK_EQ(set(1000, 1100), "max_hz=1100 min_hz=1000 1100");
    CHECK_EQ(set(1000, 1101), "max_hz=1101 min_hz=1000 1101");
    // An emptied field counts as 0, below what the field accepts.
    CHECK_EQ(set(0, 5000), "max_hz=5000 min_hz=0 5000");
    // One end at a time
    const auto store = storeWith({{"max_hz", 1500}});
    CHECK(changeSetting(row("min_hz"), *store, 1450));
    CHECK_EQ(storedIn(*store), "max_hz=1550 min_hz=1450 ");
    CHECK(changeSetting(row("max_hz"), *store, 1000));
    CHECK_EQ(storedIn(*store), "max_hz=1550 min_hz=1450 ");
    CHECK(!changeSetting(row("min_hz"), *store, 9));
    CHECK(!changeSetting(row("max_hz"), *store, 96001));
    CHECK(!changeSetting(row("max_hz"), *store, 999));
    CHECK(!changeSetting(row("min_hz"), *store, 2001));
    CHECK_EQ(storedBy("min_hz", 10), "max_hz=20000 min_hz=10 ");
    CHECK_EQ(storedBy("min_hz", 2000), "max_hz=20000 min_hz=2000 ");
    CHECK_EQ(storedBy("max_hz", 1000), "max_hz=1000 min_hz=20 ");
    CHECK_EQ(storedBy("max_hz", 96000), "max_hz=96000 min_hz=20 ");
}

TEST(coloursAndPresets) {
    CHECK_EQ(storedBy("custom_color_low", 0xC0102031), "colormap=-1 custom_color_low=3222282289 ");
    CHECK_EQ(storedBy("grid_color_dark", 0xC0102037), "grid_color_dark=3222282295 ");
    CHECK_EQ(storedBy("colormap", -1), "colormap=-1 ");
    const auto preset = makeMemorySettings(), whole = makeMemorySettings();
    CHECK(changeSetting(row("colormap"), *preset, 12));
    config::applyColormap(*whole, 12);
    CHECK_EQ(preset->keys("foo_jl_spectrogram.").size(), 9u);
    whole->setInt("foo_jl_spectrogram.colormap", 12);
    CHECK_EQ(storedIn(*preset), storedIn(*whole));
}

// A page that shows only these again is right about all the others.
TEST(whatElseChanges) {
    for (const SettingRow& changed : page) {
        if (changed.key.empty()) continue;
        std::vector<double> values;
        for (const auto& c : changed.choices) values.push_back(static_cast<double>(c.first));
        if (values.empty()) values = {changed.low, changed.high};
        const auto store = storeWith({{"max_hz", 1050}});
        for (double value : values) {
            std::vector<double> before;
            for (const SettingRow& r : page) before.push_back(shownNumber(r, *store));
            changeSetting(changed, *store, value);
            const auto told = alsoChanged(changed);
            for (std::size_t i = 0; i < page.size(); ++i) {
                if (page[i].id == changed.id || shownNumber(page[i], *store) == before[i]) continue;
                CHECK(std::find(told.begin(), told.end(), page[i].id) != told.end());
            }
        }
        for (const std::string& id : alsoChanged(changed)) CHECK(id != changed.id && !row(id).key.empty());
    }
}

TEST(rowsThatShareALine) {
    std::string text;
    for (const SettingRow& r : page) {
        if (r.kind == Kind::Heading) text += "\n" + std::to_string(r.column) + r.label + ":";
        else text += (r.sameLine ? "+" : " ") + (r.id.empty() ? r.label.empty() ? "hint" : r.label : r.id);
    }
    CHECK_EQ(text, "\n0Analysis: analysis_mode fft_size window channel freq_scale min_hz+max_hz"
                   "\n0Colours: colormap custom_color_floor+custom_color_low+custom_color_mid+custom_color_peak hint Panel"
                   " Light mode+bg_color_light+grid_color_light Dark mode+bg_color_dark+grid_color_dark Use+color_mode grid_opacity"
                   "\n1Display: top_db range_db slope_tenths scroll_speed"
                   "\n1Layout: orientation reverse_scroll full_screen_orientation"
                   "\n1Labels: show_freq_axis show_legend freq_font_size+db_font_size");
}

TEST(groupsOfTheColormapMenu) {
    std::string starts;
    for (const SettingRow& r : page)
        for (const auto& [number, name] : r.choices) if (startsGroup(r, number)) starts += r.id + " " + name + ",";
    CHECK_EQ(starts, "colormap Inferno,colormap Default (Blue),");
}
