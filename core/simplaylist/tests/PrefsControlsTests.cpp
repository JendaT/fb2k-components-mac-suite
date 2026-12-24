//
//  PrefsControlsTests.cpp
//  foo_simplaylist_mac
//
//  The Preferences control table (core/simplaylist/PrefsControls.h, p9-design P9-3, N14, A2b): ids unique, each the key it writes; the
//  keys exactly a frozen list, without the config prefix; each default equal to its ConfigDefaults.h constant (that
//  header is SDK-free, <cstdint> only); each control's kind and what it tells the panels, as the pre-P9 page's handlers
//  do; which page it is on (S47); and the lookup by id. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/PrefsControls.h"
#include "simplaylist/ConfigDefaults.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <iterator>
#include <set>
#include <string>

using namespace jl::simplaylist;

using Kind = PrefsControl::Kind;
using Notify = PrefsControl::Notify;
using Page = PrefsControl::Page;

namespace {

struct Expected {
    const char *key;
    int64_t defaultValue;
    Kind kind;
    Notify notify;
    Page page;
};

// Frozen: a key added, removed or renamed is a conscious edit here, and the probe's prefs trial (P9-4) then drives it.
const Expected kExpected[] = {
    {"display_size", simplaylist_config::kDefaultDisplaySize, Kind::Popup, Notify::Settings, Page::Main},
    {"column_header_size", simplaylist_config::kDefaultColumnHeaderSize, Kind::Popup, Notify::Settings, Page::Main},
    {"header_accent_color", simplaylist_config::kDefaultHeaderAccentColor, Kind::Popup, Notify::Settings, Page::Main},
    {"header_display_style", simplaylist_config::kDefaultHeaderDisplayStyle, Kind::Popup, Notify::Settings, Page::Main},
    {"group_header_spacing", simplaylist_config::kDefaultGroupHeaderSpacing, Kind::Popup, Notify::Settings, Page::Main},
    {"inline_album_spacing", simplaylist_config::kDefaultInlineAlbumSpacing, Kind::Popup, Notify::Settings, Page::Main},
    {"glass_background", simplaylist_config::kDefaultGlassBackground, Kind::Checkbox, Notify::Settings, Page::Main},
    {"now_playing_shading", simplaylist_config::kDefaultNowPlayingShading, Kind::Checkbox, Notify::Redraw, Page::Main},
    {"dim_parentheses", simplaylist_config::kDefaultDimParentheses, Kind::Checkbox, Notify::Redraw, Page::Main},
    {"show_group_duration", simplaylist_config::kDefaultShowGroupDuration, Kind::Checkbox, Notify::Redraw, Page::Main},
    {"debug_rendering", simplaylist_config::kDefaultDebugRendering, Kind::Checkbox, Notify::Redraw, Page::Behavior},
    {"drag_to_finder_move", simplaylist_config::kDefaultDragToFinderMove, Kind::Checkbox,
     Notify::Redraw, Page::Behavior},
    {"queue_display_style", simplaylist_config::kDefaultQueueDisplayStyle, Kind::Popup, Notify::Redraw, Page::Main},
    {"doubleclick_preserves_queue", simplaylist_config::kDefaultDoubleClickPreservesQueue, Kind::Checkbox,
     Notify::None, Page::Behavior},
    {"keep_playing_playlist", simplaylist_config::kDefaultKeepPlayingPlaylist, Kind::Checkbox,
     Notify::None, Page::Behavior},
    {"finder_open_behavior", simplaylist_config::kDefaultFinderOpenBehavior, Kind::Popup, Notify::None, Page::Behavior},
    {"sort_library_selection", simplaylist_config::kDefaultSortLibrarySelection, Kind::Checkbox,
     Notify::Immediate, Page::Behavior},
    {"show_first_subgroup_header", simplaylist_config::kDefaultShowFirstSubgroupHeader, Kind::Checkbox,
     Notify::Settings, Page::Main},
    {"hide_single_subgroup", simplaylist_config::kDefaultHideSingleSubgroup, Kind::Checkbox,
     Notify::Settings, Page::Main},
    {"display_style", simplaylist_config::kDefaultDisplayStyle, Kind::Popup, Notify::Settings, Page::Main},
    {"linked_display_style", simplaylist_config::kDefaultLinkedDisplayStyle, Kind::Popup, Notify::Settings, Page::Main},
    {"search_display_style", simplaylist_config::kDefaultSearchDisplayStyle, Kind::Popup, Notify::Settings, Page::Main},
    {"radio_display_style", simplaylist_config::kDefaultRadioDisplayStyle, Kind::Popup, Notify::Settings, Page::Main},
    {"rows_group_headers", simplaylist_config::kDefaultRowsGroupHeaders, Kind::Popup, Notify::Settings, Page::Main},
    {"grid_tile_size", simplaylist_config::kDefaultGridTileSize, Kind::Popup, Notify::Settings, Page::Main},
    {"album_art_size", simplaylist_config::kDefaultAlbumArtSize, Kind::Slider, Notify::Settings, Page::Main},
    {"album_colors", simplaylist_config::kDefaultAlbumColors, Kind::Checkbox, Notify::Settings, Page::Main},
    {"search_engine", simplaylist_config::kDefaultSearchEngine, Kind::Popup, Notify::None, Page::Behavior},
    {"search_mode", simplaylist_config::kDefaultSearchMode, Kind::Popup, Notify::Settings, Page::Behavior},
    {"search_split_local", simplaylist_config::kDefaultSearchSplitLocal, Kind::Checkbox,
     Notify::Settings, Page::Behavior},
    {"link_click", simplaylist_config::kDefaultLinkClick, Kind::Popup, Notify::Redraw, Page::Behavior},
};

}  // namespace

int main() {
    g_context = "the rows";
    CHECK_EQ(kPrefsControlCount, std::size(kExpected), "one row per frozen key");
    CHECK_EQ(kPrefsControlCount, 31,
             "31 controls: 22 from the design's list, album_art_size (N14), album_colors (P13 S1), search_engine (U2-2), "
             "linked_display_style and search_display_style (A2b), search_mode and search_split_local (S43), "
             "link_click (S47), radio_display_style (S50)");

    std::set<std::string> ids;
    std::set<std::string> keys;
    for (const PrefsControl &control : kPrefsControls) {
        CHECK(control.id != nullptr && control.id[0] != '\0', "an id");
        CHECK(control.key != nullptr && control.key[0] != '\0', "a key");
        ids.insert(control.id);
        keys.insert(control.key);
        CHECK(std::strcmp(control.id, control.key) == 0, "each id is the key it writes");
        CHECK(std::strncmp(control.key, "foo_simplaylist_mac.", 20) != 0, "keys go without the config prefix");
    }
    CHECK_EQ(ids.size(), kPrefsControlCount, "ids are unique");
    CHECK_EQ(keys.size(), kPrefsControlCount, "keys are unique");

    g_context = "the frozen list";
    const std::size_t count = std::min(kPrefsControlCount, std::size(kExpected));
    for (std::size_t i = 0; i < count; i++) {
        const PrefsControl &control = kPrefsControls[i];
        const Expected &expected = kExpected[i];
        g_context = std::string("row ") + expected.key;
        CHECK(std::strcmp(control.key, expected.key) == 0, "the key, in order");
        CHECK_EQ(control.defaultValue, expected.defaultValue, "the default is ConfigDefaults.h's");
        CHECK(control.kind == expected.kind, "the kind");
        CHECK(control.notify == expected.notify, "what the handler tells the panels");
        CHECK(control.page == expected.page, "the page");
    }

    g_context = "defaults as numbers";
    // The constants' values as the page shows them, so a changed default shows here too.
    CHECK_EQ(prefsControlById("display_size")->defaultValue, 1, "Normal row size");
    CHECK_EQ(prefsControlById("now_playing_shading")->defaultValue, 1, "highlight on");
    CHECK_EQ(prefsControlById("album_art_size")->defaultValue, 64, "64 px");
    CHECK_EQ(prefsControlById("drag_to_finder_move")->defaultValue, 0, "copy by default");
    CHECK_EQ(prefsControlById("link_click")->defaultValue, 0, "a click on a link opens it");
    CHECK_EQ(prefsControlById("album_colors")->defaultValue, 0, "album colors off: opt-in");
    CHECK_EQ(prefsControlById("linked_display_style")->defaultValue, 1, "linked playlists in Rows");
    CHECK_EQ(prefsControlById("search_display_style")->defaultValue, -1, "the search view the same as playlists");
    CHECK_EQ(prefsControlById("radio_display_style")->defaultValue, 1, "radios in Rows");

    g_context = "lookup";
    for (const PrefsControl &control : kPrefsControls) {
        CHECK(prefsControlById(control.id) == &control, control.id);
    }
    CHECK(prefsControlById("") == nullptr, "no empty id");
    CHECK(prefsControlById("group_presets") == nullptr, "the presets aren't one control's");
    CHECK(prefsControlById("library_selection_sort_pattern") == nullptr, "nor is the library sort pattern");
    CHECK(prefsControlById("group_column_width") == nullptr, "album_art_size's second key isn't a control");
    CHECK(prefsControlById("display_siz") == nullptr, "a prefix doesn't match");

    TEST_MAIN_END();
}
