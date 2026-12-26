//
//  SeekbarSettingsPageTests.cpp
//  foo_wave_seekbar_mac
//
//  The preferences as data: what each row shows for what is stored, what it
//  stores, what can be changed when, and the cache's texts. The page with its
//  controls is in the Mac's WaveformPreferencesTests.
//

#include "TestSupport.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/SeekbarSettingsPage.h"

#include <algorithm>
#include <set>
#include <tuple>

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;

namespace {

struct Page {
    std::unique_ptr<SettingsStore> store = makeMemorySettings();
    std::vector<SettingRow> rows;
    explicit Page(bool grids = true) : rows(settingsPage(grids)) {}

    const SettingRow &row(std::string_view id) {
        const auto it = std::ranges::find(rows, id, &SettingRow::id);
        CHECK(it != rows.end(), std::string(id).c_str());
        return it == rows.end() ? rows.front() : *it;
    }
    void set(const char *key, std::int64_t value) { store->setInt(key, value); }
    std::int64_t stored(const char *key) { return store->getInt(key, -99); }
    std::int64_t shown(std::string_view id) { return static_cast<std::int64_t>(settingValue(row(id), *store)); }
    bool can(std::string_view id) {
        const SettingRow &r = row(id);
        return !r.enabled || r.enabled(*store);
    }
    bool change(std::string_view id, double value) { return changeSetting(row(id), *store, value); }
};

void testRows() {
    TEST_CASE("the rows");
    Page p;
    std::set<std::string> ids, keys, cards;
    for (const SettingRow &r : p.rows) {
        CHECK(r.id.empty() || ids.insert(r.id).second, ("one of each: " + r.id).c_str());
        if (!r.key.empty()) {
            keys.insert(r.key);
            CHECK(r.key == "foo_wave_seekbar." + r.id, r.key.c_str());
        }
        if (r.kind == SettingRow::Kind::Heading) cards.insert(r.id);
        if (r.kind == SettingRow::Kind::Choice) CHECK(offersChoice(r, *p.store, static_cast<std::int64_t>(settingValue(r, *p.store))), r.id.c_str());
    }
    CHECK(keys.size() == 35, "all but the locks, what the cog stores and the kept buffer");
    for (const int columns : { 2, 3 }) {
        std::set<std::string> placed = { rowid::kCache };
        for (const auto &column : cardColumns(columns)) placed.insert(column.begin(), column.end());
        CHECK(placed == cards && static_cast<int>(cardColumns(columns).size()) == columns, "every card has a place");
    }
}

void testUnknown() {
    TEST_CASE("stored numbers that aren't on offer");
    Page p;
    p.set(kKeyWaveformStyle, 7);
    CHECK(p.shown("waveform_style") == StyleTwoTone, "style: the default");
    p.set(kKeyBodyTint, 9);
    CHECK(p.shown("body_tint") == BodyTintStrong, "tint: the nearest");
    p.set(kKeyDisplayMode, 3);
    CHECK(p.shown("display_mode") == ChannelsStereo, "channels: the default");
    p.set(kKeyMixerOutputBufferMs, 75);
    CHECK(p.shown("mixer_output_buffer_ms") == 100, "buffer: the default");
    p.set(kKeyPhraseLength, 64);
    CHECK(p.shown("phrase_length") == 32, "phrases: the default");
    p.set(kKeyCursorEffect, CursorEffectTrail);
    CHECK(p.shown("cursor_effect") == CursorEffectGradient, "a retired effect");
    p.set(kKeyClipMarkerOpacity, 5);
    CHECK(settingText(p.row("clip_marker_opacity"), *p.store) == "20%", "brightness: the nearest");
    // The page shows the first choice for these two, the seekbar draws the default
    p.set(kKeyGradientBands, 5);
    p.set(kKeyTextSize, 11);
    const SeekbarSettings drawn = SeekbarSettings::read(*p.store);
    CHECK(p.shown("gradient_bands") == 0 && drawn.gradientBands == 8, "gradient bands");
    CHECK(p.shown("overlay_text_size") == 10 && drawn.textSize == 14, "text size");
    p.set(kKeyCacheSizeMB, 99999);
    CHECK(storedSetting(p.row("cache_size_mb"), *p.store) == 99999, "a field has what is stored");
}

void testEnabled() {
    TEST_CASE("what can be changed");
    Page p;
    CHECK(!p.can("body_tint") && !p.can("gradient_bands"), "Two-tone has neither");
    p.set(kKeyWaveformStyle, StyleLayered);
    CHECK(p.can("body_tint") && !p.can("gradient_bands"), "Layered");
    p.set(kKeyWaveformStyle, StyleSolid);
    CHECK(!p.can("body_tint") && p.can("gradient_bands"), "Solid");
    CHECK(p.can("readout_position") && p.can("clip_marker_opacity") && p.can("zoom_detail") && p.can("zoom_follow"), "under what is on");
    p.set(kKeyHoverReadout, 0);
    CHECK(!p.can("readout_position") && p.can("clip_marker_opacity") && p.can("zoom_detail"), "no readout");
    p.set(kKeyClipMarkers, 0);
    CHECK(!p.can("clip_marker_opacity") && p.can("zoom_detail") && p.can("zoom_follow"), "no clip markers");
    p.set(kKeyZoomEnabled, 0);
    CHECK(!p.can("zoom_detail") && !p.can("zoom_follow"), "no zoom");
    CHECK(p.can("played_dimming") && p.can("cursor_effect") && !p.can("bpm_sync"), "no effect to sync");
    p.set(kKeyCursorEffect, CursorEffectGlow);
    CHECK(p.can("bpm_sync"), "Glow pulses");
    p.set(kKeyCursorEffect, CursorEffectParticles);
    CHECK(!p.can("bpm_sync"), "Particles go by the level");
    p.set(kKeyCursorEffect, CursorEffectGlow);
    p.set(kKeyShadePlayedPortion, 0);
    CHECK(!p.can("played_dimming") && !p.can("cursor_effect") && !p.can("bpm_sync"), "nothing shaded");
    CHECK(p.can("phrase_markers") && p.can("phrase_follow_grid") && !p.can("phrase_length") && !p.can("phrase_break_colours"), "markers off");
    p.set(kKeyPhraseMarkers, 1);
    CHECK(p.can("phrase_length") && p.can("phrase_break_colours"), "on");
    Page without(false);
    without.set(kKeyPhraseMarkers, 1);
    CHECK(!without.can("phrase_markers") && !without.can("phrase_follow_grid") && !without.can("phrase_length") && !without.can("phrase_break_colours"),
          "without BPM Analyzer");
}

void testChanges() {
    TEST_CASE("changes");
    Page p;
    CHECK(p.change("played_dimming", 28.6) && p.stored(kKeyPlayedDimming) == 28, "a slider is cut to a whole number");
    CHECK(settingText(p.row("played_dimming"), *p.store) == "28%", "its text");
    CHECK(p.change("cache_size_mb", 0) && p.stored(kKeyCacheSizeMB) == 0, "an emptied field: no limit");
    for (const auto &[id, key, high] : { std::tuple{ "cache_size_mb", kKeyCacheSizeMB, 10000 }, { "cache_retention_days", kKeyCacheRetentionDays, 3650 } }) {
        CHECK(p.change(id, 1) && p.change(id, high) && p.stored(key) == high, "up to the field's limit");
        CHECK(!p.change(id, -5) && !p.change(id, high + 1) && !p.change(id, 99999) && p.stored(key) == high, "not beyond");
        CHECK(p.change(id, 0) && p.stored(key) == 0, "emptied");
        p.set(key, 99999);
        CHECK(!p.change(id, 99999) && p.stored(key) == 99999, "one stored before stays");
    }
    CHECK(!showsInSeekbars(p.row("cache_size_mb")) && !showsInSeekbars(p.row("cache_retention_days")) && showsInSeekbars(p.row("time_ruler")),
          "whom it concerns");
    CHECK(alsoChanged(p.row("time_ruler")).empty(), "alone");

    CHECK(p.shown("theme") == 13, "P4 white at first");
    CHECK(p.change("theme", 3) && p.stored(kKeyWaveColorLight) == 0xFF5E81AC && p.shown("theme") == 3, "Nord");
    CHECK(alsoChanged(p.row("theme")) ==
              (std::vector<std::string>{ "theme", "wave_color_light", "bg_color_light", "wave_color_dark", "bg_color_dark" }), "sets four colours");
    CHECK(p.change("theme", 0) && p.shown("theme") == 3, "Custom sets none");
    CHECK(p.change("bg_color_dark", 0xC0102030) && p.stored(kKeyBgColorDark) == 0xC0102030 && p.shown("theme") == 0, "a colour of one's own");
    CHECK(alsoChanged(p.row("bg_color_dark")) == std::vector<std::string>{ "theme" }, "shows as Custom");
}

DesignChoice someDesigns(int category) {
    DesignChoice d;
    d.categories = { "Classic", "Light", "Cosmos" };
    d.category = category;
    if (category == 0) return d;
    d.designs = { { .slug = "moon", .number = 21, .title = "Moon", .tagline = "A moon.",
                    .params = { { "tilt", "Tilt", -90, 90, 12.5f }, { "glow", "Glow", 0, 1, 0.1f }, { "grain", "Grain", 0, 0.125f, 0.0625f },
                                { "speed", "Speed", 0, 5, 1 } } },
                  { .slug = "sun", .number = 24, .title = "Sun", .tagline = "A sun.", .readsWaveColour = true } };
    d.design = 0;
    return d;
}

void testDesigns() {
    TEST_CASE("categories");
    Page p;
    const auto has = [&](std::string_view id) { return std::ranges::find(p.rows, id, &SettingRow::id) != p.rows.end(); };
    CHECK(!has(rowid::kCategory), "no designs, nothing to choose");
    p.rows = settingsPage(true, someDesigns(0));
    CHECK(p.rows[1].id == rowid::kCategory && p.rows[1].choices.size() == 3 && p.shown(rowid::kCategory) == 0, "Classic");
    CHECK(has("waveform_style") && has("zoom") && has("played") && !has(rowid::kDesign), "with all that is its");
    CHECK(p.change(rowid::kCategory, 2) && p.stored("foo_wave_seekbar.render_category") == 2, "another");
    p.set("foo_wave_seekbar.render_category", 77);
    CHECK(p.shown(rowid::kCategory) == 0, "an unknown one is Classic");

    TEST_CASE("a design");
    p.rows = settingsPage(true, someDesigns(2));
    for (const char *gone : { "waveform_style", "body_tint", "gradient_bands", "display_mode", "glass_background", "played", "zoom", "level_scale" }) {
        CHECK(!has(gone), gone);
    }
    CHECK(has("scales") && has("time_ruler") && has("theme") && has("lock_relative"), "what goes for all");
    std::set<std::string> cards, placed;
    for (const SettingRow &r : p.rows) if (r.kind == SettingRow::Kind::Heading) cards.insert(r.id);
    cards.erase(rowid::kCache);
    for (const int columns : { 2, 3 }) {
        placed.clear();
        for (const auto &column : cardColumns(columns, false)) placed.insert(column.begin(), column.end());
        CHECK(placed == cards && static_cast<int>(cardColumns(columns, false).size()) == columns, "every card has a place");
    }
    CHECK(p.shown(rowid::kDesign) == 21 && p.row(rowid::kDesign).help == "A moon.", "the first");
    CHECK(p.change(rowid::kDesign, 24) && p.stored("foo_wave_seekbar.render_design_Cosmos") == 24, "by its number");
    CHECK(rebuildsPage(p.row(rowid::kDesign)) && rebuildsPage(p.row(rowid::kCategory)) && !rebuildsPage(p.row("render_quality")), "other rows");
    CHECK(p.shown("render_quality") == 0 && p.change("render_quality", 1) && p.stored("foo_wave_seekbar.render_quality") == 1, "quality");
    p.set("foo_wave_seekbar.render_quality", 2);
    CHECK(p.shown("render_quality") == 0, "anything else is High");

    TEST_CASE("its params");
    const auto text = [&](const char *name) { return settingText(p.row(std::string("render_param.moon.") + name), *p.store); };
    CHECK(text("tilt") == "12" && text("glow") == "0.10" && text("grain") == "0.0625" && text("speed") == "1.0", "decimals by the span");
    const SettingRow &tilt = p.row("render_param.moon.tilt");
    CHECK(isDesignParam(tilt) && !isDesignParam(p.row("render_quality")), "theirs");
    CHECK(changeSetting(tilt, *p.store, 33.25) && p.stored("foo_wave_seekbar.render_param.moon.tilt") == 33250000, "in millionths");
    CHECK(p.change("render_param.moon.glow", 0.3f) && p.stored("foo_wave_seekbar.render_param.moon.glow") == 300000, "rounded");
    p.set("foo_wave_seekbar.render_param.moon.tilt", 500000000);
    CHECK(settingValue(tilt, *p.store) == 90, "within its range");
    p.set("foo_wave_seekbar.render_param.sun.tilt", 5);
    resetDesign(p.rows, *p.store);
    CHECK(p.stored("foo_wave_seekbar.render_param.moon.tilt") == 12500000 && p.stored("foo_wave_seekbar.render_param.moon.glow") == 100000 &&
              p.stored("foo_wave_seekbar.render_param.sun.tilt") == 5, "back to its own defaults, and no other's");

    TEST_CASE("which colours it uses");
    std::set<std::string> hints;
    for (const bool wave : { false, true }) {
        for (const bool background : { false, true }) {
            DesignChoice d = someDesigns(1);
            d.designs[0].readsWaveColour = wave;
            d.designs[0].readsBackground = background;
            const std::vector<SettingRow> rows = settingsPage(true, d);
            const auto use = std::ranges::find(rows, "Use", &SettingRow::label);
            hints.insert((use - 1)->help);
        }
    }
    CHECK(hints.size() == 4 && !hints.contains(""), "each says so");
}

void testTexts() {
    TEST_CASE("texts");
    Page p;
    std::set<std::string> hints;
    for (const auto &[style, name] : p.row("waveform_style").choices) {
        p.set(kKeyWaveformStyle, style);
        hints.insert(styleHint(*p.store));
    }
    CHECK(hints.size() == StyleCount && !hints.contains(""), "each style has its own");
    CHECK(cacheStatus(0, 0, 0) == "Cache: 0 KB, 0 tracks", "empty");
    CHECK(cacheStatus(1048575, 7, 2) == "Cache: 1024 KB, 7 tracks (2 with fine detail)", "just below a megabyte");
    CHECK(cacheStatus(1310720, 7, 0) == "Cache: 1.2 MB, 7 tracks", "half to even, as printf");
    CHECK(clearCachePrompt().buttons == (std::vector<std::string>{ "Clear", "Cancel" }) && clearCachePrompt().cancel == 1, "asks first");
    CHECK(missingFilesPrompt(0, 0).message == "No missing files found.", "none");
    CHECK(missingFilesPrompt(1, 2048).message == "Removed 1 track whose files are gone, freeing 2 KB.", "one");
    CHECK(missingFilesPrompt(12, 3000000).message == "Removed 12 tracks whose files are gone, freeing 2.9 MB.", "more");
}

}  // namespace

int main() {
    testRows();
    testUnknown();
    testEnabled();
    testChanges();
    testDesigns();
    testTexts();
    return testsupport::summarize("SeekbarSettingsPageTests");
}
