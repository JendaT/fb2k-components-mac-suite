//
//  SettingsReaderTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for SettingsReader: every setting's key, its default, and what a stored value no build writes reads as.
//  Run by Scripts/build.sh.
//

#include "simplaylist/SettingsReader.h"
#include "TestHarness.h"

#include <memory>
#include <vector>

using namespace jl::simplaylist;

namespace {

std::string full(const char *key) { return std::string("foo_simplaylist_mac.") + key; }

double rowHeightOf(int64_t size) { return 100 + (double)size; }

SimPlaylistSettings read(jl::SettingsStore &store) { return readSettings(store, {"h", "s", "g"}, rowHeightOf); }

void testDefaults() {
    g_context = "an empty config";
    const auto store = jl::makeMemorySettings();
    SimPlaylistSettings expected;
    expected.headerPattern = "h";
    expected.subgroupPattern = "s";
    expected.groupPattern = "g";
    expected.rowHeight = 101;
    expected.headerHeight = 107;
    CHECK_EQ(diffSettings(read(*store), expected), 0u, "every default");
    CHECK(readDisplayStyle(*store) == acceptedDisplayStyle(0), "the style");
    CHECK_EQ(readKindStyle(*store, PlaylistKind::Linked), (int64_t)1, "linked: Rows");
    CHECK_EQ(readKindStyle(*store, PlaylistKind::Search), (int64_t)-1, "search: Same as Playlists");
    CHECK_EQ(readKindStyle(*store, PlaylistKind::Radio), (int64_t)1, "radio: Rows");
    CHECK_EQ(readKindStyle(*store, PlaylistKind::Main), (int64_t)1, "main has none, and reads linked's");
    CHECK(readSearchMode(*store) == SearchMode::Preview && !readSearchSplitLocal(*store), "the search element");
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), 80.0, "the group column");
    CHECK(readKeepPlayingPlaylist(*store) && readSortLibrarySelection(*store), "the guard and the sort are on");
    CHECK(!readLibrarySelectionSortPattern(*store).empty(), "with a pattern");
    CHECK_EQ(readFinderOpenBehavior(*store), (int64_t)0, "the replacement stays");
    CHECK(readFinderOpenTarget(*store) == "Inbox", "the target");
    CHECK(store->keys("foo_simplaylist_mac.").empty(), "reading writes nothing");
}

void testNumbers() {
    using Settings = SimPlaylistSettings;
    const struct { const char *key; int64_t Settings::*field; int64_t stored, read; } rows[] = {
        {"display_size", &Settings::displaySize, 2, 2},          {"group_header_spacing", &Settings::groupHeaderSpacing, 2, 2},
        {"header_display_style", &Settings::headerStyle, 3, 3},  {"inline_album_spacing", &Settings::inlineSpacing, 2, 2},
        {"inline_album_spacing", &Settings::inlineSpacing, -1, simplaylist_config::kInlineSpacingInset},
        {"inline_album_spacing", &Settings::inlineSpacing, 99, simplaylist_config::kInlineSpacingInset},
        {"display_style", &Settings::displayStyle, 2, 2},        {"display_style", &Settings::displayStyle, 7, 0},
        {"rows_group_headers", &Settings::rowsGroupHeaders, 0, 0},
        {"rows_group_headers", &Settings::rowsGroupHeaders, 7, acceptedRowsGroupHeaders(7)},
        {"grid_tile_size", &Settings::gridTileSize, 2, 2},
        {"grid_tile_size", &Settings::gridTileSize, 7, acceptedGridTileSize(7)},
        {"queue_display_style", &Settings::queueStyle, 1, 1},    {"column_header_size", &Settings::headerBarSize, 2, 2},
        {"header_accent_color", &Settings::accentMode, 1, 1},    {"link_click", &Settings::linkClick, 1, 1},
        {"link_click", &Settings::linkClick, 2, 0},
    };
    for (const auto &row : rows) {
        g_context = row.key;
        const auto store = jl::makeMemorySettings();
        store->setInt(full(row.key), row.stored);
        CHECK_EQ(read(*store).*row.field, row.read, "the number");
    }
}

void testSwitches() {
    using Settings = SimPlaylistSettings;
    const struct { const char *key; bool Settings::*field; } rows[] = {
        {"show_first_subgroup_header", &Settings::showFirstSubgroup}, {"hide_single_subgroup", &Settings::hideSingleSubgroup},
        {"now_playing_shading", &Settings::nowPlayingShading},        {"dim_parentheses", &Settings::dimParentheses},
        {"show_group_duration", &Settings::showGroupDuration},        {"glass_background", &Settings::glass},
        {"debug_rendering", &Settings::debugRendering},               {"drag_to_finder_move", &Settings::dragToFinderMove},
        {"album_colors", &Settings::albumColors},
    };
    for (const auto &row : rows) {
        g_context = row.key;
        for (bool on : {false, true}) {
            const auto store = jl::makeMemorySettings();
            store->setBool(full(row.key), on);
            CHECK_EQ(read(*store).*row.field, on, "the switch");
        }
    }
}

void testHeights() {
    g_context = "heights";
    const auto store = jl::makeMemorySettings();
    store->setInt(full("display_size"), 2);
    store->setInt(full("group_header_spacing"), 2);
    store->setInt(full("album_art_size"), 96);
    const SimPlaylistSettings settings = read(*store);
    CHECK_DOUBLE_EQ(settings.rowHeight, 102.0, "the rows' for the size");
    CHECK_DOUBLE_EQ(settings.headerHeight, 114.0, "a header's from that and the spacing");
    CHECK_DOUBLE_EQ(settings.albumArtSize, 96.0, "the cover");
}

void testStyleKeys() {
    const struct { DisplayStyleKey key; const char *name; } rows[] = {
        {DisplayStyleKey::DisplayStyle, "display_style"},             {DisplayStyleKey::HeaderStyle, "header_display_style"},
        {DisplayStyleKey::RowsGroupHeaders, "rows_group_headers"},    {DisplayStyleKey::GridTileSize, "grid_tile_size"},
        {DisplayStyleKey::LinkedDisplayStyle, "linked_display_style"}, {DisplayStyleKey::SearchDisplayStyle, "search_display_style"},
        {DisplayStyleKey::RadioDisplayStyle, "radio_display_style"},
    };
    const auto store = jl::makeMemorySettings();
    int64_t value = 10;
    for (const auto &row : rows) {
        g_context = row.name;
        storeDisplayStyleKeyWrite(*store, {row.key, ++value});
        CHECK_EQ(store->getInt(full(row.name), -9), value, "stored under its key");
    }
    CHECK_EQ(store->keys("foo_simplaylist_mac.").size(), (size_t)7, "and under no other");

    g_context = "kind styles";
    const struct { PlaylistKind kind; const char *name; int64_t fallback; } kinds[] = {
        {PlaylistKind::Linked, "linked_display_style", 1}, {PlaylistKind::Search, "search_display_style", -1},
        {PlaylistKind::Radio, "radio_display_style", 1}};
    for (const auto &kind : kinds) {
        for (int64_t stored = -2; stored <= 3; stored++) {
            store->setInt(full(kind.name), stored);
            CHECK_EQ(readKindStyle(*store, kind.kind), stored < -1 || stored > 2 ? kind.fallback : stored, kind.name);
        }
    }
}

void testStoring() {
    g_context = "storing";
    const auto store = jl::makeMemorySettings();
    CHECK(!storeSearchMode(*store, SearchMode::Preview), "the mode it has");
    CHECK(!storeSearchSplitLocal(*store, false), "the split it has");
    CHECK(store->keys("foo_simplaylist_mac.").empty(), "writes nothing");
    CHECK(storeSearchMode(*store, SearchMode::Instant) && readSearchMode(*store) == SearchMode::Instant, "another mode");
    CHECK(storeSearchSplitLocal(*store, true) && readSearchSplitLocal(*store), "another split");
    CHECK_EQ(store->getInt(full("search_mode"), -1), (int64_t)1, "the mode's key");
    CHECK(store->getBool(full("search_split_local"), false), "the split's");
    storeAlbumColors(*store, true);
    CHECK(read(*store).albumColors, "album colors");

    g_context = "the cover's size";
    storeAlbumArtSize(*store, 60, 80);
    CHECK_EQ(store->getInt(full("album_art_size"), -1), (int64_t)60, "stored");
    CHECK_EQ(store->getInt(full("group_column_width"), -1), (int64_t)-1, "the column fits it, and isn't written");
    storeAlbumArtSize(*store, 128, 80);
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), 140.0, "a wider column");
    storeAlbumArtSize(*store, 64, 80);
    CHECK_DOUBLE_EQ(readGroupColumnWidth(*store), 80.0, "and back to the width from before the drag");

    g_context = "an empty text";
    store->setString(full("finder_open_target_playlist"), "");
    CHECK(readFinderOpenTarget(*store) == "Inbox", "reads as none");
    store->setString(full("finder_open_target_playlist"), "Later");
    CHECK(readFinderOpenTarget(*store) == "Later", "a name");
    store->setString(full("library_selection_sort_pattern"), "%title%");
    CHECK(readLibrarySelectionSortPattern(*store) == "%title%", "the sort's pattern");
    store->setInt(full("finder_open_behavior"), 2);
    CHECK_EQ(readFinderOpenBehavior(*store), (int64_t)2, "the preference");
    store->setBool(full("keep_playing_playlist"), false);
    store->setBool(full("sort_library_selection"), false);
    CHECK(!readKeepPlayingPlaylist(*store) && !readSortLibrarySelection(*store), "both off");
}

}  // namespace

int main() {
    testDefaults();
    testNumbers();
    testSwitches();
    testHeights();
    testStyleKeys();
    testStoring();
    TEST_MAIN_END();
}
