//
//  PrefsControls.h
//  foo_simplaylist_mac
//
//  Every pop-up, checkbox and slider of the Preferences page that stores one setting (p9-design P9-3, P9-D7; N14 adds
//  album_art_size, P13 S1 album_colors, U2-2 search_engine, A2b linked_display_style and search_display_style, S43
//  search_mode and search_split_local): the control's id, which P9-4's page sets as its identifier so the probe can find
//  it, the key it writes (without ConfigHelper.h's "foo_simplaylist_mac." prefix), the key's default from ConfigDefaults.h,
//  and what the page's handler tells the panels after the write. The handlers keep their own logic; this table names the
//  controls for the page, the tests and the probe.
//
//  - Settings: posts SimPlaylistSettingsChangedNotification. display_style, rows_group_headers, grid_tile_size and the two
//    kind styles are stored through the loader's storeDisplayStyleKeyWrite, as the Display Style menu stores them.
//  - Redraw: posts SimPlaylistRedrawNeededNotification.
//  - None: writes the key and nothing else; it's read where it's used.
//  - Immediate: acts at once beyond the write: sort_library_selection sorts the library selection playlist.
//
//  album_art_size is the one control with two keys: saveAlbumArtSize also writes group_column_width when the art column's
//  fit changes it.
//
//  The group presets (group_presets, the pattern fields), the library sort pattern and the Layout Lines playlist aren't
//  rows: no single control stores them. Nor is the "Browsing and Search" card's checkbox: it writes the suite key
//  jl.browsing.enabled, not one of SimPlaylist's (Integration/PlayRouterService.h, storeBrowsingMode).
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/PrefsControlsTests.cpp.
//

#pragma once

#include "ConfigDefaults.h"

#include <cstddef>
#include <cstdint>
#include <iterator>
#include <string_view>

namespace simplaylist {

struct PrefsControl {
    enum class Kind { Popup, Checkbox, Slider };
    enum class Notify { Settings, Redraw, None, Immediate };

    const char *id;        // the control's identifier
    const char *key;       // the key it writes, without the prefix
    int64_t defaultValue;  // the key's default: an item index, 0 or 1, pixels, or a kind's style (-1 to 2)
    Kind kind;
    Notify notify;
};

inline constexpr PrefsControl kPrefsControls[] = {
    {"display_size", "display_size", simplaylist_config::kDefaultDisplaySize, PrefsControl::Kind::Popup,
     PrefsControl::Notify::Settings},
    {"column_header_size", "column_header_size", simplaylist_config::kDefaultColumnHeaderSize,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"header_accent_color", "header_accent_color", simplaylist_config::kDefaultHeaderAccentColor,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"header_display_style", "header_display_style", simplaylist_config::kDefaultHeaderDisplayStyle,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"group_header_spacing", "group_header_spacing", simplaylist_config::kDefaultGroupHeaderSpacing,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"inline_album_spacing", "inline_album_spacing", simplaylist_config::kDefaultInlineAlbumSpacing,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"glass_background", "glass_background", simplaylist_config::kDefaultGlassBackground,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Settings},
    {"now_playing_shading", "now_playing_shading", simplaylist_config::kDefaultNowPlayingShading,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Redraw},
    {"dim_parentheses", "dim_parentheses", simplaylist_config::kDefaultDimParentheses, PrefsControl::Kind::Checkbox,
     PrefsControl::Notify::Redraw},
    {"show_group_duration", "show_group_duration", simplaylist_config::kDefaultShowGroupDuration,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Redraw},
    {"debug_rendering", "debug_rendering", simplaylist_config::kDefaultDebugRendering, PrefsControl::Kind::Checkbox,
     PrefsControl::Notify::Redraw},
    {"drag_to_finder_move", "drag_to_finder_move", simplaylist_config::kDefaultDragToFinderMove,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Redraw},
    {"queue_display_style", "queue_display_style", simplaylist_config::kDefaultQueueDisplayStyle,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Redraw},
    {"doubleclick_preserves_queue", "doubleclick_preserves_queue",
     simplaylist_config::kDefaultDoubleClickPreservesQueue, PrefsControl::Kind::Checkbox,
     PrefsControl::Notify::None},
    {"keep_playing_playlist", "keep_playing_playlist", simplaylist_config::kDefaultKeepPlayingPlaylist,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::None},
    {"finder_open_behavior", "finder_open_behavior", simplaylist_config::kDefaultFinderOpenBehavior,
     PrefsControl::Kind::Popup, PrefsControl::Notify::None},
    {"sort_library_selection", "sort_library_selection", simplaylist_config::kDefaultSortLibrarySelection,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Immediate},
    {"show_first_subgroup_header", "show_first_subgroup_header",
     simplaylist_config::kDefaultShowFirstSubgroupHeader, PrefsControl::Kind::Checkbox,
     PrefsControl::Notify::Settings},
    {"hide_single_subgroup", "hide_single_subgroup", simplaylist_config::kDefaultHideSingleSubgroup,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Settings},
    {"display_style", "display_style", simplaylist_config::kDefaultDisplayStyle, PrefsControl::Kind::Popup,
     PrefsControl::Notify::Settings},
    // A2b (display-profiles design A.5): the kinds' own styles, under the Style pop-up. Their values run -1 to 2 ("Same as
    // Playlists", List, Rows, Grid), each at the item one higher (Core/KindStyle.h's kindPopup*).
    {"linked_display_style", "linked_display_style", simplaylist_config::kDefaultLinkedDisplayStyle,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"search_display_style", "search_display_style", simplaylist_config::kDefaultSearchDisplayStyle,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"rows_group_headers", "rows_group_headers", simplaylist_config::kDefaultRowsGroupHeaders,
     PrefsControl::Kind::Popup, PrefsControl::Notify::Settings},
    {"grid_tile_size", "grid_tile_size", simplaylist_config::kDefaultGridTileSize, PrefsControl::Kind::Popup,
     PrefsControl::Notify::Settings},
    {"album_art_size", "album_art_size", simplaylist_config::kDefaultAlbumArtSize, PrefsControl::Kind::Slider,
     PrefsControl::Notify::Settings},
    {"album_colors", "album_colors", simplaylist_config::kDefaultAlbumColors, PrefsControl::Kind::Checkbox,
     PrefsControl::Notify::Settings},
    // U2-2: the "Browsing and Search" card's engine. Local reads it at each search, and drops the other engine's index.
    {"search_engine", "search_engine", simplaylist_config::kDefaultSearchEngine, PrefsControl::Kind::Popup,
     PrefsControl::Notify::None},
    // S43 (K2, K5): under the engine, the search mode and Local's split, which the search strip's right-click menu changes
    // too. Only a jl_search element reads them.
    {"search_mode", "search_mode", simplaylist_config::kDefaultSearchMode, PrefsControl::Kind::Popup,
     PrefsControl::Notify::Settings},
    {"search_split_local", "search_split_local", simplaylist_config::kDefaultSearchSplitLocal,
     PrefsControl::Kind::Checkbox, PrefsControl::Notify::Settings},
};
inline constexpr std::size_t kPrefsControlCount = std::size(kPrefsControls);

// The row with that id, or nullptr.
inline const PrefsControl *prefsControlById(std::string_view id) {
    for (const PrefsControl &control : kPrefsControls) {
        if (id == control.id) return &control;
    }
    return nullptr;
}

}  // namespace simplaylist
