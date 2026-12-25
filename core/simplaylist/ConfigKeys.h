//
//  ConfigKeys.h
//  foo_simplaylist_mac
//
//  The config's keys. ConfigDefaults.h has their default values.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

// Config key prefix
static const char* const kPrefix = "foo_simplaylist_mac.";

// Group configuration keys.
//
// kGroupPresets holds the preset list AND the active index, in its "active_index"
// field. A separate "active_preset_index" key used to shadow the latter: only
// the preferences page wrote and read it, while the playlist panel took the
// index from the JSON, so switching preset updated the mirror and changed
// nothing visible. The key is retired — stale values may still sit in existing
// config stores, where they are simply ignored.
static const char* const kGroupPresets = "group_presets";
// A kGroupPresets that couldn't be decoded in full, copied here before anything replaces it, and
// never read by the code except to see if the copy is already there.
static const char* const kGroupPresetsCorrupt = "group_presets.corrupt";
// Set (1) once the preset "Album artist - album / cover" has been added to the stored list, found there, or found in no
// stored list (the defaults hold it), so it is added once and a user who removes it never gets it back (D356, P11-2;
// Core/GroupPreset.h, addGroupPresetOnce).
static const char* const kAlbumArtistPresetAdded = "preset_album_artist_added";

// Column configuration keys
static const char* const kColumns = "columns";
static const char* const kCustomColumns = "custom_columns";  // User-defined column templates
// kColumns as it was before stable ids, written once and never read by the code. The way
// back if a migration goes wrong in a way it can't see (ColumnMigration.h).
static const char* const kColumnsPreIds = "columns.pre_ids";
// The columns the Rows style draws, the same document as kColumns. Nothing stored is the default set,
// an empty list is none.
static const char* const kRowsColumns = "rows_columns";
// A malformed kColumns, kCustomColumns or kRowsColumns, copied here before anything may replace it, and
// never read by the code except to see if the copy is already there.
static const char* const kColumnsCorrupt = "columns.corrupt";
static const char* const kCustomColumnsCorrupt = "custom_columns.corrupt";
static const char* const kRowsColumnsCorrupt = "rows_columns.corrupt";

// Appearance keys
static const char* const kGroupColumnWidth = "group_column_width";
static const char* const kAlbumArtSize = "album_art_size";

// Behavior keys
static const char* const kNowPlayingShading = "now_playing_shading";

// Header display style: 0 = above tracks, 1 = album art aligned,
// 2 = inline (no header row), 3 = under album art (no header row)
static const char* const kHeaderDisplayStyle = "header_display_style";

// Show first subgroup header (e.g., "Disc 1" even when there's only one disc)
static const char* const kShowFirstSubgroupHeader = "show_first_subgroup_header";

// Dim text in parentheses (both () and [])
static const char* const kDimParentheses = "dim_parentheses";

// Hide subgroups if there's only one in the album (e.g., hide "Disc 1" if album only has Disc 1)
static const char* const kHideSingleSubgroup = "hide_single_subgroup";

// Display size: 0 = compact (smaller), 1 = normal (default), 2 = large
static const char* const kDisplaySize = "display_size";

// Column header bar size: 0 = compact, 1 = normal (default), 2 = large
static const char* const kColumnHeaderSize = "column_header_size";

// Column header accent color: 0 = none, 1 = tinted
static const char* const kHeaderAccentColor = "header_accent_color";

// Glass (transparent) background - allows content behind to show through
static const char* const kGlassBackground = "glass_background";

// Album colors (experimental, P13 S1): a tint per album group from its cover (core/simplaylist/ArtWash.h). 0 = off, 1 = on.
static const char* const kAlbumColors = "album_colors";

// Group header spacing: 0 = compact, 1 = normal, 2 = larger
// (matches kDefaultGroupHeaderSpacing below and the preferences popup)
static const char* const kGroupHeaderSpacing = "group_header_spacing";

// All List header styles share the original Inline key. 0 = Close, 1/2 = full rows, 3 = Inset.
static const char* const kInlineAlbumSpacing = "inline_album_spacing";

// Display style (core/simplaylist/DisplayStyle.h): 0 = List, 1 = Rows, 2 = Grid. A style this build can't draw reads as List.
static const char* const kDisplayStyle = "display_style";
// Rows' group headers: 1 = light, 0 = none
static const char* const kRowsGroupHeaders = "rows_group_headers";
// Grid's tile size: 0 = small, 1 = medium, 2 = large
static const char* const kGridTileSize = "grid_tile_size";
// Display style by playlist kind (display-profiles design A.2, core/simplaylist/KindStyle.h): linked playlists', the search
// view's and a source's radios' (S50).
// -1 = "Same as Playlists" (display_style), 0 = List, 1 = Rows, 2 = Grid; missing, or any other value, reads as the default
// (ConfigDefaults.h). Nothing writes a default: only the user's change writes one.
static const char* const kLinkedDisplayStyle = "linked_display_style";
static const char* const kSearchDisplayStyle = "search_display_style";
static const char* const kRadioDisplayStyle = "radio_display_style";

// Debug rendering: show diagnostic text on rendering anomalies
static const char* const kDebugRendering = "debug_rendering";

// Drag to Finder: move files by default (instead of copy)
static const char* const kDragToFinderMove = "drag_to_finder_move";

// A click on a linked tag, such as an artist (S47, S48): 0 opens it in the Browser, 1 edits the tag; any other value
// reads as 0 (SimPlaylistSettings.h's acceptedLinkClick). Written only when the user changes it.
static const char* const kLinkClick = "link_click";

// Queue column display style: 0 = brackets [1], 1 = accent color
static const char* const kQueueDisplayStyle = "queue_display_style";

// Double-click preserves playback queue instead of flushing it
static const char* const kDoubleClickPreservesQueue = "doubleclick_preserves_queue";

// Keep playback continuation in the playlist the playing track is in.
// Library viewers (ReFacets) redirect the "playing playlist" to their hidden
// selection-mirror playlist while browsing; when enabled, SimPlaylist detects
// the redirect and points continuation back at the playing track's playlist.
static const char* const kKeepPlayingPlaylist = "keep_playing_playlist";

// Re-sort the library viewer's selection playlist by a pattern each time its
// contents change. ReFacets refills it in its own order on every click.
static const char* const kSortLibrarySelection = "sort_library_selection";
static const char* const kLibrarySelectionSortPattern = "library_selection_sort_pattern";

// The jl_search element's Local engine (unified-search design S30): 0 foobar2000's search index, 1 SimPlaylist's own
// text index. Query syntax runs on foobar2000's whatever this says.
static const char* const kSearchEngine = "search_engine";

// The jl_search element's split of Local (U3-1 P6, H7; a test setting): 1 shows Local as two sources, Library and
// Elsewhere (core/simplaylist/LocalScope.h); 0 as one. Written by the search strip's right-click menu and Preferences.
static const char* const kSearchSplitLocal = "search_split_local";

// The jl_search element's mode (unified-search design S43, core/simplaylist/SearchElementPolicy.h): 1 Instant, the Browser fills while
// typing; any other value Preview. Written only when the user changes it, in the same two places.
static const char* const kSearchMode = "search_mode";

// Show total album duration appended to group header text
static const char* const kShowGroupDuration = "show_group_duration";

// Behavior when files arrive from outside foobar2000 (Finder open, etc.)
// 0 = default (replace active playlist), 1 = append to current playlist, 2 = send to named playlist
static const char* const kFinderOpenBehavior = "finder_open_behavior";
static const char* const kFinderOpenTargetPlaylist = "finder_open_target_playlist";
// Last pattern entered in the context menu's "Sort by..." prompt.
static const char* const kLastSortPattern = "last_sort_pattern";

// The welcome sheet answered (p8-design P8-3, Z5): the sheet version answered, kWelcomeSheetVersion (1 for 2.0), absent
// until Skip or Done writes it (core/simplaylist/WelcomeSheetPolicy.h, Integration/WelcomeCoordinator.mm).
static const char* const kWelcomeSeen = "welcome_seen";

// The key as the store has it.
inline std::string getFullKey(const char* key) {
    return std::string(kPrefix) + key;
}

}  // namespace simplaylist_config
JL_COMPONENT_END
