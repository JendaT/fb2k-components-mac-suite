//
//  PrefsPagesTests.cpp
//  foo_simplaylist_mac
//
//  The two preferences pages (PrefsPages.h, PrefsLayout.h) as a platform draws them from nothing else: a page's rows
//  against the table of settings, what each shows, takes, stores and tells, a reset, the pages without what a platform
//  lacks, the cards' places, and the texts that change.
//

#include "TestHarness.h"

#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PrefsControls.h"
#include "simplaylist/PrefsPages.h"
#include "simplaylist/PrefsText.h"
#include "simplaylist/SettingsReader.h"

#include <cstdint>
#include <limits>
#include <set>

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::simplaylist_config;
using Kind = SettingRow::Kind;

namespace {

#define CHECK_TEXT(actual, expected, what) CHECK(std::string(actual) == std::string(expected), what)

const PrefsPage kMain = mainPrefsPage({"First", "Second"}, {"Listening"});
const PrefsPage kBehavior = behaviorPrefsPage();

const PrefsRow &rowNamed(std::string_view id) {
    const PrefsRow *row = findRow(kMain, id);
    if (!row) row = findRow(kBehavior, id);
    CHECK(row != nullptr, std::string(id).c_str());
    return row ? *row : kMain.cards[0].rows[0];
}

std::int64_t stored(SettingsStore &store, const char *key) { return store.getInt(getFullKey(key), -99); }

void wholePages() {
    g_context = "the pages";
    std::set<std::string> ids;
    for (const PrefsPage *page : {&kMain, &kBehavior}) {
        for (const PrefsCard &card : page->cards) {
            CHECK(ids.insert(card.id).second && !card.title.empty(), card.id.c_str());
            for (const PrefsRow &row : card.rows) {
                g_context = row.row.id;
                CHECK(!row.row.id.empty() && ids.insert(row.row.id).second, "an id of its own");
                CHECK(row.helpTopic.empty() == row.helpMarkup.empty(), "a help has a topic and a text");
                CHECK((row.row.kind == Kind::Text) == row.pattern.has_value(), "the texts are patterns");
                CHECK(!row.pattern || (row.readPattern && row.writePattern), "which read and write themselves");
                CHECK(!row.row.label.empty() || !row.row.help.empty() || row.under || row.row.kind == Kind::Choice, "says what it is");
            }
        }
    }
    std::size_t found = 0;
    for (const PrefsControl &control : kPrefsControls) {
        g_context = control.id;
        const PrefsRow *const row = findRow(control.page == PrefsControl::Page::Main ? kMain : kBehavior, control.id);
        CHECK(row != nullptr, "on its page");
        if (!row) continue;
        found++;
        CHECK_TEXT(row->row.key, getFullKey(control.key), "its key");
        CHECK_DOUBLE_EQ(row->row.fallback, (double)control.defaultValue, "its default");
        auto store = makeMemorySettings();
        CHECK(row->row.kind != Kind::Choice || offersChoice(row->row, *store, control.defaultValue), "which is one of its items");
        CHECK_DOUBLE_EQ(settingValue(row->row, *store), (double)control.defaultValue, "what an empty store shows");
    }
    CHECK_EQ(found, std::size(kPrefsControls), "every setting");
}

void storing() {
    for (const PrefsPage *page : {&kMain, &kBehavior}) {
        for (const PrefsCard &card : page->cards) {
            for (const PrefsRow &row : card.rows) {
                if (row.row.key.empty() || row.pattern) continue;
                g_context = row.row.id;
                std::vector<double> values;
                for (const auto &[value, item] : row.row.choices) values.push_back((double)value);
                if (row.row.kind == Kind::Toggle) values = {0, 1};
                if (row.row.kind == Kind::Slider) values = {40, 120, 300};
                CHECK(values.size() > 1, "something to choose");
                for (const double value : values) {
                    auto store = makeMemorySettings();
                    const bool quiet = (row.row.id == "search_mode" || row.row.id == "search_split_local") && value == row.row.fallback;
                    CHECK(changeRow(row, *store, value) == !quiet, "taken");
                    CHECK_EQ(store->getInt(row.row.key, -99), quiet ? -99 : (std::int64_t)value, "stored as it is");
                    CHECK_DOUBLE_EQ(settingValue(row.row, *store), value, "and shown");
                    const std::vector<std::string> keys{row.row.key};
                    CHECK(tellsFor(keys) == (row.tell == Tell::Nobody ? std::vector<Tell>() : std::vector<Tell>{row.tell}),
                          "the key tells whom the row tells");
                }
            }
        }
    }
    g_context = "odd stored values";
    auto store = makeMemorySettings();
    for (const std::int64_t odd : {std::numeric_limits<std::int64_t>::min(), std::int64_t(-7), std::int64_t(9),
                                   std::numeric_limits<std::int64_t>::max()}) {
        const auto shown = [&](const char *key) {
            store->setInt(getFullKey(key), odd);
            return settingValue(rowNamed(key).row, *store);
        };
        CHECK_DOUBLE_EQ(shown(kDisplaySize), odd < 0 ? 0 : 2, "the nearest item");
        CHECK_DOUBLE_EQ(shown(kHeaderDisplayStyle), odd < 0 ? 0 : 3, "the nearest header");
        CHECK_DOUBLE_EQ(shown(kDisplayStyle), 0, "an unknown style is List");
        CHECK_DOUBLE_EQ(shown(kLinkClick), 0, "an unknown click");
        CHECK_DOUBLE_EQ(shown(kSearchMode), 0, "an unknown search mode");
        CHECK_DOUBLE_EQ(shown(kSearchEngine), 0, "an unknown engine");
        CHECK_DOUBLE_EQ(shown(kLinkedDisplayStyle), (double)kDefaultLinkedDisplayStyle, "an unknown style of a kind");
        CHECK_EQ(stored(*store, kDisplaySize), odd, "and nothing is written");
    }
    CHECK(!changeRow(rowNamed(kDisplaySize), *store, 7), "no such item");
    CHECK_EQ(stored(*store, kDisplaySize), std::numeric_limits<std::int64_t>::max(), "so nothing is stored");

    g_context = "the art's size";
    store = makeMemorySettings();
    changeRow(rowNamed(kAlbumArtSize), *store, 300);
    CHECK(readGroupColumnWidth(*store) > 300, "its column makes room");
    store = makeMemorySettings();
    const double before = readGroupColumnWidth(*store);
    ArtSizeDrag drag;
    drag.change(*store, 300, true);
    CHECK(readGroupColumnWidth(*store) > before, "wider while dragged");
    drag.change(*store, 60, false);
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), before, "and back, as before the drag");
    drag.change(*store, 300, false);
    drag.change(*store, 60, false);
    CHECK(readGroupColumnWidth(*store) > 300, "without a drag it stays");
}

void enabling() {
    g_context = "what takes input";
    auto store = makeMemorySettings();
    const auto states = [&] {
        std::string out;
        for (const char *id : {kRowsGroupHeaders, kGridTileSize, kHeaderDisplayStyle, kGroupHeaderSpacing, kInlineAlbumSpacing}) {
            out += rowNamed(id).row.enabled(*store) ? '1' : '0';
        }
        return out;
    };
    CHECK_TEXT(states(), "10111", "List, with linked playlists and radios in Rows");
    changeRow(rowNamed(kHeaderDisplayStyle), *store, 2);
    CHECK_TEXT(states(), "10101", "Inline's header has no height of its own");
    for (const char *id : {kLinkedDisplayStyle, kSearchDisplayStyle, kRadioDisplayStyle}) changeRow(rowNamed(id), *store, -1);
    changeRow(rowNamed(kDisplayStyle), *store, 2);
    CHECK_TEXT(states(), "01000", "all in Grid");

    const PrefsRow &sort = rowNamed(prefs_row::kLibrarySortPattern);
    for (const bool on : {false, true}) {
        changeRow(rowNamed(kSortLibrarySelection), *store, on);
        CHECK(sort.row.enabled(*store) == on, "the sort pattern goes with its checkbox");
    }

    g_context = "the group presets";
    const PrefsRow &preset = rowNamed(prefs_row::kPreset), &box = rowNamed(prefs_row::kGroupPatternOn);
    const PrefsRow &header = rowNamed(prefs_row::kHeaderPattern), &group = rowNamed(prefs_row::kGroupPattern);
    const PrefsRow &sub = rowNamed(prefs_row::kSubgroupPattern);
    CHECK(changeRow(preset, *store, 1), "the second one");
    CHECK_DOUBLE_EQ(settingValue(preset.row, *store), 1, "is active");
    header.writePattern(*store, "");
    CHECK(!box.row.enabled(*store) && !group.row.enabled(*store), "no header, no group pattern");
    header.writePattern(*store, "[%album%]");
    CHECK(box.row.enabled(*store) && !group.row.enabled(*store), "with a header the box");
    CHECK(changeRow(box, *store, 1), "ticked");
    CHECK(group.row.enabled(*store), "with the box the field");
    CHECK_TEXT(group.readPattern(*store), presets::kDefaultGroupingPattern, "filled in");
    group.writePattern(*store, "");
    CHECK_DOUBLE_EQ(settingValue(box.row, *store), 0, "none, so off");
    sub.writePattern(*store, "Side");
    CHECK_TEXT(sub.readPattern(*store), "Side", "the subgroup");
    changeRow(preset, *store, 0);
    CHECK(sub.readPattern(*store) != "Side", "each preset has its own");
    changeRow(preset, *store, 1);
    CHECK_TEXT(header.readPattern(*store) + "|" + sub.readPattern(*store), "[%album%]|Side", "and keeps it");
}

void resetting() {
    g_context = "reset";
    auto store = makeMemorySettings();
    CHECK(resetPage(kMain, *store).empty() && resetPage(kBehavior, *store).empty(), "an empty store is at its defaults");
    changeRow(rowNamed(kDisplaySize), *store, 0);
    changeRow(rowNamed(kGlassBackground), *store, !kDefaultGlassBackground);
    changeRow(rowNamed(kDebugRendering), *store, 1);
    rowNamed(prefs_row::kHeaderPattern).writePattern(*store, "mine");
    rowNamed(prefs_row::kLibrarySortPattern).writePattern(*store, "%title%");
    const std::vector<std::string> main = resetPage(kMain, *store), behavior = resetPage(kBehavior, *store);
    CHECK(main == (std::vector<std::string>{getFullKey(kGlassBackground), getFullKey(kDisplaySize)}), "what changed on the main page");
    CHECK(behavior == (std::vector<std::string>{getFullKey(kLibrarySelectionSortPattern), getFullKey(kDebugRendering)}), "and on Behavior");
    CHECK(tellsFor(main) == std::vector<Tell>{Tell::Settings}, "the panels hear once");
    CHECK(tellsFor(behavior) == (std::vector<Tell>{Tell::Redraw, Tell::SortLibrary}), "each once");
    CHECK_EQ(stored(*store, kDisplaySize), kDefaultDisplaySize, "the default");
    CHECK_TEXT(rowNamed(prefs_row::kLibrarySortPattern).readPattern(*store), kDefaultLibrarySelectionSortPattern, "the default pattern");
    CHECK_TEXT(rowNamed(prefs_row::kHeaderPattern).readPattern(*store), "mine", "the presets are the user's");
    CHECK(tellsFor(std::vector<std::string>{"other.key", prefs_row::kBrowsing, getFullKey(kGroupPresets)}) ==
              (std::vector<Tell>{Tell::Settings, Tell::Browsing}),
          "the presets and the suite's switch");
}

void resettingPlainly() {
    g_context = "a reset of the plain list";
    auto store = makeMemorySettings();
    const PrefsRow &preset = rowNamed(prefs_row::kPreset), &box = rowNamed(prefs_row::kGroupPatternOn);
    changeRow(preset, *store, 1);
    changeRow(box, *store, 1);
    changeRow(rowNamed(kDisplaySize), *store, 0);
    const std::string presets = store->getString(getFullKey(kGroupPresets), "");
    for (const PrefsPage *page : {&kMain, &kBehavior}) {
        for (const SettingRow &row : settingRows(*page)) {
            if (row.kind == Kind::Toggle || row.kind == Kind::Choice || row.kind == Kind::Slider) changeSetting(row, *store, row.fallback);
            if (row.kind == Kind::Text) store->setString(row.key, row.textFallback);
        }
    }
    CHECK_EQ(stored(*store, kDisplaySize), kDefaultDisplaySize, "the settings");
    CHECK_TEXT(store->getString(getFullKey(kGroupPresets), ""), presets, "not the presets");
    CHECK(settingValue(preset.row, *store) == 1 && settingValue(box.row, *store) == 1, "nor the active one");

    g_context = "the art's column";
    store = makeMemorySettings();
    store->setInt(getFullKey(kGroupColumnWidth), 60);
    changeRow(rowNamed(kAlbumArtSize), *store, 40);
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), 60, "wide enough for a small one");
    CHECK(resetPage(kMain, *store) == (std::vector<std::string>{getFullKey(kAlbumArtSize), getFullKey(kGroupColumnWidth)}),
          "a reset that widens it says so");
    CHECK(readGroupColumnWidth(*store) > 60, "for the default size");
    changeRow(rowNamed(kAlbumArtSize), *store, 300);
    const double wide = readGroupColumnWidth(*store);
    CHECK(resetPage(kMain, *store) == std::vector<std::string>{getFullKey(kAlbumArtSize)}, "one that needn't");
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), wide, "leaves the width");
}

// What the Mac's page has in its own code or doesn't use, and another page has only from here.
void properties() {
    const auto listed = [](auto has) {
        std::string out;
        for (const PrefsPage *page : {&kMain, &kBehavior}) {
            for (const PrefsCard &card : page->cards) {
                for (const PrefsRow &row : card.rows) {
                    if (has(row)) out += (out.empty() ? "" : " ") + row.row.id;
                }
            }
        }
        return out;
    };
    g_context = "properties";
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.warns; }), "drag_to_finder_move", "a warning");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.under; }), "grouping_pattern library_selection_sort_pattern", "under a checkbox");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.status; }), "clear_art_cache", "a status beside it");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.row.sameLine; }), "copy_layout_line", "beside the row before");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.hintLines == 3; }), "radio_display_style link_click", "three lines of hint");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.hintLines != 3 && r.hintLines != 1; }), "", "one for the others");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.row.wholeSteps; }), "album_art_size", "whole steps");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.pattern && r.tell == Tell::Settings; }),
               "header_pattern grouping_pattern subgroup_pattern", "patterns of the panels");
    CHECK_TEXT(listed([](const PrefsRow &r) { return r.tell == Tell::SortLibrary; }),
               "sort_library_selection library_selection_sort_pattern", "the library's sorting");
    const SettingRow &size = rowNamed(kAlbumArtSize).row;
    CHECK(size.low == 40 && size.high == 300, "the slider's range");
    auto store = makeMemorySettings();
    changeSetting(size, *store, 99.9);
    CHECK_EQ(stored(*store, kAlbumArtSize), 99, "cut to a whole one");
}

void lookingOnly() {
    g_context = "a damaged list of presets";
    auto store = makeMemorySettings();
    const std::string damaged = R"({"presets":[{"name":"First","header":{"pattern":"a"}},{"header":{}}]})";
    store->setString(getFullKey(kGroupPresets), damaged);
    for (const PrefsPage *page : {&kMain, &kBehavior}) {
        for (const PrefsCard &card : page->cards) {
            for (const PrefsRow &row : card.rows) {
                if (row.row.enabled) row.row.enabled(*store);
                if (row.readPattern) row.readPattern(*store);
                settingValue(row.row, *store);
            }
        }
    }
    CHECK_EQ(store->keys(kPrefix).size(), std::size_t(1), "a look writes nothing");
    rowNamed(prefs_row::kHeaderPattern).writePattern(*store, "b");
    CHECK_TEXT(store->getString(getFullKey(kGroupPresetsCorrupt), ""), damaged, "a change sets it aside first");

    g_context = "a page without the presets' names";
    const PrefsPage page = mainPrefsPage();
    PrefsRow preset = *findRow(page, prefs_row::kPreset);
    store = makeMemorySettings();
    CHECK(!changeRow(preset, *store, 1) && store->keys(kPrefix).empty(), "refuses every preset");
    preset.row.choices = {{0, "First"}, {1, "Second"}};
    CHECK(changeRow(preset, *store, 1) && settingValue(preset.row, *store) == 1, "until it has them");
}

void leavingOut() {
    g_context = "without what a platform lacks";
    PrefsPage page = mainPrefsPage();
    const std::string_view lacks[] = {"glass_background", "album_colors", prefs_row::kWelcomeSheet, prefs_card::kLayoutLines};
    leaveOut(page, lacks);
    CHECK_EQ(page.cards.size(), std::size_t(4), "a card less");
    CHECK_EQ(page.mostColumns, 3, "which was all of the fourth column");
    CHECK(!findRow(page, "part.panel") && findRow(page, "part.column_header"), "no part without rows");
    leaveOut(page, std::vector<std::string_view>{"header_display_style", "group_header_spacing", "inline_album_spacing", "show_group_duration"});
    CHECK(!findRow(page, "part.group_headers") && findRow(page, "part.column_header"), "also between two others");
    const std::vector<SettingRow> rows = settingRows(page);
    std::size_t headings = 0, want = page.cards.size();
    for (const PrefsCard &card : page.cards) want += card.rows.size();
    want -= 5;  // the presets' rows
    for (const SettingRow &row : rows) headings += row.id.starts_with("card.");
    CHECK_EQ(rows.size(), want, "all in one list");
    CHECK_EQ(headings, page.cards.size(), "under the cards' titles");
    CHECK_EQ(rows[0].column, 0, "in the first column");
    PrefsPage behavior = behaviorPrefsPage();
    leaveOut(behavior, std::vector<std::string_view>{"card.browsing_search"});
    CHECK_EQ(behavior.cards.size(), std::size_t(1), "a card by its id");
}

void places() {
    using namespace prefs_layout;
    g_context = "columns";
    CHECK_DOUBLE_EQ(pageWidth(2), 660, "two");
    CHECK_DOUBLE_EQ(pageWidth(3), 978, "three");
    CHECK_DOUBLE_EQ(pageWidth(4), 1296, "four");
    CHECK_EQ(columnsForWidth(993.5, 2), 2, "not yet");
    CHECK_EQ(columnsForWidth(994, 2), 3, "16 pt past where three fit");
    CHECK_EQ(columnsForWidth(978, 3), 3, "still");
    CHECK_EQ(columnsForWidth(977.5, 3), 2, "no longer");
    CHECK_EQ(columnsForWidth(5000, 2), 4, "at most four");
    CHECK_EQ(columnsForWidth(5000, 2, 2), 2, "or what the page has");
    CHECK_EQ(columnsForWidth(std::numeric_limits<double>::quiet_NaN(), 4), 2, "no width");

    g_context = "cards";
    const std::vector<double> heights{100, 200, 30, 40, 50};
    PlacedCards placed = placeCards(kMain, heights, 2);
    CHECK((placed.at == std::vector<Point>{{20, 52}, {338, 52}, {20, 168}, {20, 214}, {20, 270}}), "two columns");
    CHECK((placed.bottoms == std::vector<double>{320, 252}), "their ends");
    CHECK_DOUBLE_EQ(placed.lowest, 320, "the lower one");
    placed = placeCards(kMain, heights, 3);
    CHECK((placed.at == std::vector<Point>{{20, 52}, {338, 52}, {656, 52}, {20, 168}, {20, 224}}), "three columns");
    placed = placeCards(kMain, heights, 9);
    CHECK((placed.at == std::vector<Point>{{20, 52}, {338, 52}, {656, 52}, {20, 168}, {974, 52}}), "four columns");
    placed = placeCards(kBehavior, std::vector<double>{10, 20}, 4);
    CHECK((placed.at == std::vector<Point>{{20, 52}, {338, 52}}), "Behavior stays in two");
    placed = placeCards(kMain, {}, 2);
    CHECK_DOUBLE_EQ(placed.lowest, 36, "no card yet");
}

void texts() {
    g_context = "a pattern's line";
    const std::string warning = patternTypoWarning("%trackno%"), note = patternFieldNote("%year%");
    CHECK((patternLine(PatternUse::Grouping, "", "%trackno%", "7", true) == PatternLine{warning, true, "", "Replace with %tracknumber%"}), "a typo");
    CHECK((patternLine(PatternUse::Grouping, "", "%year%", "1999", true) == PatternLine{"Preview: 1999", false, note, ""}), "a note");
    CHECK((patternLine(PatternUse::Grouping, "", "", "", true) == PatternLine{}), "empty");
    CHECK((patternLine(PatternUse::Grouping, "", "%trackno%", "7", false) == PatternLine{}), "not in use");
    CHECK((patternLine(PatternUse::Sorting, "Fixed", "%title%", "", true) == PatternLine{"Fixed", false, "", ""}), "a fixed line");
    CHECK((patternLine(PatternUse::Sorting, "Fixed", "%albumartist%", "", true) == PatternLine{"Fixed", false, "", ""}), "a note on grouping");
    CHECK((patternLine(PatternUse::Sorting, "Fixed", "%trackno%", "", false) == PatternLine{warning, true, "", ""}), "no button for a field that is off");
    CHECK_EQ(fixedPatternLines(rowNamed(prefs_row::kHeaderPattern)).size(), std::size(kPatternTypos), "each typo");
    CHECK_TEXT(fixedPatternLines(rowNamed(prefs_row::kLibrarySortPattern)).back(), prefs_text::kLibrarySortNote, "and the row's own");

    g_context = "a preview";
    const std::string x199(199, 'x'), none = "(empty \xE2\x80\x94 fields may be missing on this track)";
    CHECK_TEXT(previewOf(" \t\n"), none, "blank");
    CHECK_TEXT(previewOf("\xFF\xFE"), none, "no text at all");
    CHECK_TEXT(previewOf(" a "), " a ", "as it is");
    CHECK_TEXT(previewOf(x199 + "y"), x199 + "y", "200 units");
    CHECK_TEXT(previewOf(x199 + "yz"), x199 + "y...", "201");
    CHECK_TEXT(previewOf(x199 + "\xF0\x9F\x8E\xB5"), x199 + "\xF0\x9F\x8E\xB5...", "a character over the cut stays whole");
    CHECK_TEXT(previewOf(x199 + "e\xCC\x81 more"), x199 + "e\xCC\x81...", "with its accent");

    g_context = "numbers and names";
    CHECK_TEXT(coverCacheText((7ull << 20) + 5000), "Cover cache: 7 MB", "whole megabytes");
    CHECK_TEXT(artSizeText(20), "20 px", "the stored size");
    CHECK_TEXT(artSizeText(std::numeric_limits<std::int64_t>::max()), "9223372036854775807 px", "whatever it is");
    auto store = makeMemorySettings();
    CHECK_TEXT(settingText(rowNamed(kAlbumArtSize).row, *store), artSizeText(kDefaultAlbumArtSize), "the row says the same");
    const PlaylistRef playlist = *PlaylistRef::parse("{00000001-0002-0003-0405-060708090A0B}");
    CHECK_TEXT(linePlaylist("", playlist).name, "(no name)", "no name");
    CHECK_TEXT(linePlaylist("\xFF", playlist).name, "(no name)", "nor a broken one");
    CHECK_TEXT(linePlaylist("Mine", playlist).line, bindLayoutLine(playlist), "its line");
    CHECK_EQ(activePreset({{}, {}}, 5), std::size_t(0), "no such preset");
    CHECK_EQ(activePreset({{}, {}}, -1), std::size_t(0), "nor that");
    CHECK_EQ(activePreset({{}, {}}, 1), std::size_t(1), "this one");
}

}  // namespace

int main() {
    wholePages();
    storing();
    enabling();
    resetting();
    resettingPlainly();
    properties();
    lookingOnly();
    leavingOut();
    places();
    texts();
    TEST_MAIN_END();
}
