//
//  ConfigHelper.h
//  foo_simplaylist_mac
//
//  Configuration persistence via fb2k::configStore
//

#pragma once
#include "../fb2k_sdk.h"
#include "ConfigRead.h"
#include <exception>
#include <string>

#if SIMPLAYLIST_PROBE
// The reference shots' config overlay, compiled out of normal builds. While it's on,
// reads look in memory first and writes stay there. Each answers false when it has
// nothing to say, and the real store goes on as usual. Keys are without kPrefix.
// Integration/OpenPathProbe.mm has these, and docs/OPEN_PATH_PROBE.md says why.
namespace spl_probe {
bool configOverlayReadInt(const char* key, int64_t* out);
bool configOverlayReadString(const char* key, std::string* out);
bool configOverlayWriteInt(const char* key, int64_t value);
bool configOverlayWriteString(const char* key, const char* value);
}  // namespace spl_probe
#endif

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

// Column configuration keys
static const char* const kColumns = "columns";
static const char* const kCustomColumns = "custom_columns";  // User-defined column templates
// kColumns as it was before stable ids, written once and never read by the code. The way
// back if a migration goes wrong in a way it can't see (ColumnMigration.h).
static const char* const kColumnsPreIds = "columns.pre_ids";
// A malformed kColumns or kCustomColumns, copied here before anything may replace it, and
// never read by the code except to see if the copy is already there.
static const char* const kColumnsCorrupt = "columns.corrupt";
static const char* const kCustomColumnsCorrupt = "custom_columns.corrupt";

// Appearance keys
static const char* const kSubgroupHeight = "subgroup_height";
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

// Group header spacing: 0 = compact, 1 = normal, 2 = larger
// (matches kDefaultGroupHeaderSpacing below and the preferences popup)
static const char* const kGroupHeaderSpacing = "group_header_spacing";

// Inline header style only: empty rows between albums, 0 = close, 1, 2.
// Replaces Group Header Spacing there (the Inline header row is a plain row).
static const char* const kInlineAlbumSpacing = "inline_album_spacing";

// Debug rendering: show diagnostic text on rendering anomalies
static const char* const kDebugRendering = "debug_rendering";

// Drag to Finder: move files by default (instead of copy)
static const char* const kDragToFinderMove = "drag_to_finder_move";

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

// Show total album duration appended to group header text
static const char* const kShowGroupDuration = "show_group_duration";

// Behavior when files arrive from outside foobar2000 (Finder open, etc.)
// 0 = default (replace active playlist), 1 = append to current playlist, 2 = send to named playlist
static const char* const kFinderOpenBehavior = "finder_open_behavior";
static const char* const kFinderOpenTargetPlaylist = "finder_open_target_playlist";
// Last pattern entered in the context menu's "Sort by..." prompt.
static const char* const kLastSortPattern = "last_sort_pattern";

// Default values - row heights sized for 13pt font
static const int64_t kDefaultRowHeight = 22;
static const int64_t kDefaultSubgroupHeight = 24;
static const int64_t kDefaultGroupColumnWidth = 80;  // Album art column width
static const int64_t kDefaultAlbumArtSize = 64;      // Album art size in pixels
static const bool kDefaultNowPlayingShading = true;
static const int64_t kDefaultHeaderDisplayStyle = 0;  // 0 = above tracks
static const bool kDefaultShowFirstSubgroupHeader = true;  // Show "Disc 1" etc.
static const bool kDefaultDimParentheses = true;  // Dim text in () and []
static const bool kDefaultHideSingleSubgroup = false;  // Don't hide single subgroups by default
static const int64_t kDefaultDisplaySize = 1;  // 0=compact, 1=normal, 2=large
static const int64_t kDefaultColumnHeaderSize = 1;  // 0=compact, 1=normal, 2=large
static const int64_t kDefaultHeaderAccentColor = 0;  // 0=none, 1=tinted
static const bool kDefaultGlassBackground = false;   // Opaque background by default
static const int64_t kDefaultGroupHeaderSpacing = 1; // 0=compact, 1=normal, 2=larger
static const int64_t kDefaultInlineAlbumSpacing = 1; // empty rows between albums (Inline style)
static const bool kDefaultDebugRendering = false;     // Hide debug diagnostics by default
static const bool kDefaultDragToFinderMove = false;   // Copy files by default when dragging to Finder
static const int64_t kDefaultQueueDisplayStyle = 0;   // 0=brackets [1], 1=accent color
static const bool kDefaultDoubleClickPreservesQueue = true;   // Default: preserve queue on double-click
static const bool kDefaultKeepPlayingPlaylist = true;         // Default: guard playing playlist while browsing library
static const bool kDefaultSortLibrarySelection = true;        // Default: each artist's albums oldest first
static const char* const kDefaultLibrarySelectionSortPattern =
    "%album artist% - %date% - %album% - %discnumber% - %tracknumber%";
static const bool kDefaultShowGroupDuration = false;  // Default: don't show duration in group header
static const int64_t kDefaultFinderOpenBehavior = 0;  // 0=replace (default fb2k), 1=append, 2=named
static const char* const kDefaultFinderOpenTargetPlaylist = "Inbox";

// Helper functions
inline std::string getFullKey(const char* key) {
    return std::string(kPrefix) + key;
}

inline int64_t getConfigInt(const char* key, int64_t defaultValue) {
#if SIMPLAYLIST_PROBE
    int64_t overlaid;
    if (spl_probe::configOverlayReadInt(key, &overlaid)) return overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            return store->getConfigInt(getFullKey(key).c_str(), defaultValue);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue;
}

inline void setConfigInt(const char* key, int64_t value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteInt(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            store->setConfigInt(getFullKey(key).c_str(), value);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

inline bool getConfigBool(const char* key, bool defaultValue) {
    return getConfigInt(key, defaultValue ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// NOTE: A stored empty string is indistinguishable from a missing key — both
// return defaultValue. Callers rely on this: writing "" is the deliberate
// idiom for deleting a persisted entry (e.g. per-playlist group caches).
inline std::string getConfigString(const char* key, const char* defaultValue) {
#if SIMPLAYLIST_PROBE
    std::string overlaid;
    if (spl_probe::configOverlayReadString(key, &overlaid)) {
        return overlaid.empty() ? (defaultValue ? defaultValue : "") : overlaid;
    }
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) {
            return defaultValue ? defaultValue : "";
        }

        // Pass nullptr as default to detect if key exists
        fb2k::stringRef result = store->getConfigString(getFullKey(key).c_str(), nullptr);

        // Defensive: check validity before any access
        if (!result.is_valid() || result.get_ptr() == nullptr) {
            return defaultValue ? defaultValue : "";
        }

        // Safe access with additional null check
        const char* cstr = result->c_str();
        if (cstr != nullptr && cstr[0] != '\0') {
            return std::string(cstr);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue ? defaultValue : "";
}

inline void setConfigString(const char* key, const char* value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) {
            store->setConfigString(getFullKey(key).c_str(), value);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// What getConfigString can't say: whether the key is really empty, or the store failed to
// answer. Fills out on Value only. As there, a stored empty string is Missing.
inline ConfigRead readConfigString(const char* key, std::string& out) {
    out.clear();
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayReadString(key, &out)) {
        return out.empty() ? ConfigRead::Missing : ConfigRead::Value;
    }
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return ConfigRead::Unreadable;

        // Pass nullptr as default to detect if key exists
        fb2k::stringRef result = store->getConfigString(getFullKey(key).c_str(), nullptr);
        if (!result.is_valid() || result.get_ptr() == nullptr) return ConfigRead::Missing;

        const char* cstr = result->c_str();
        if (cstr == nullptr || cstr[0] == '\0') return ConfigRead::Missing;
        out = cstr;
        return ConfigRead::Value;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    out.clear();
    return ConfigRead::Unreadable;
}

// setConfigString, saying whether the store took it. True means the store's cache did: read
// it back, and even then a later flush can still fail unseen (SDK/configStore.h). Refuses
// an empty value, since storing one is the delete idiom.
inline bool setConfigStringChecked(const char* key, const char* value) {
    if (value == nullptr || value[0] == '\0') return false;
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return true;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return false;
        store->setConfigString(getFullKey(key).c_str(), value);
        return true;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
    return false;
}

// Default group presets JSON
inline const char* getDefaultGroupPresetsJSON() {
    return R"JSON({
  "presets": [
    {
      "name": "Artist - album / cover",
      "sorting_pattern": "%path_sort%",
      "header": {
        "pattern": "[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]",
        "display": "text"
      },
      "group_column": {
        "pattern": "[%album%]",
        "display": "front"
      },
      "subgroups": [
        {
          "pattern": "[Disc %discnumber%]",
          "display": "text"
        }
      ]
    },
    {
      "name": "Album",
      "sorting_pattern": "%path_sort%",
      "header": {
        "pattern": "[%album%]",
        "display": "text"
      },
      "group_column": {
        "pattern": "[%album%]",
        "display": "front"
      },
      "subgroups": [
        {
          "pattern": "[Disc %discnumber%]",
          "display": "text"
        }
      ]
    }
  ],
  "active_index": 0
})JSON";
}

// Default columns JSON
inline const char* getDefaultColumnsJSON() {
    return R"JSON({
  "columns": [
    {"id": "builtin.playing", "name": "Playing", "pattern": "", "width": 24, "alignment": "center"},
    {"id": "builtin.tracknumber", "name": "#", "pattern": "%tracknumber%", "width": 32, "alignment": "right"},
    {"id": "builtin.title", "name": "Title", "pattern": "%title%", "width": 250, "alignment": "left", "auto_resize": true},
    {"id": "builtin.artist", "name": "Artist", "pattern": "%artist%", "width": 150, "alignment": "left", "auto_resize": true},
    {"id": "builtin.duration", "name": "Duration", "pattern": "%length%", "width": 50, "alignment": "right"}
  ]
})JSON";
}

// Sanitize playlist name for use as a config key component.
// Replaces non-alphanumeric/underscore/dash chars with '_', truncates to 64 chars.
inline std::string sanitizePlaylistName(const char* name) {
    if (!name) return "";
    std::string result;
    result.reserve(64);
    for (const char* p = name; *p && result.size() < 64; ++p) {
        char c = *p;
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
            (c >= '0' && c <= '9') || c == '_' || c == '-') {
            result += c;
        } else {
            result += '_';
        }
    }
    return result;
}

// Build a config key for storing group cache for a playlist.
// Returns "group_cache.<sanitized_name>"
inline std::string groupCacheKey(const char* playlistName) {
    return std::string("group_cache.") + sanitizePlaylistName(playlistName);
}

} // namespace simplaylist_config
