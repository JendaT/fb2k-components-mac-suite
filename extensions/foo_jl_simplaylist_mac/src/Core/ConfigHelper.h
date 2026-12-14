//
//  ConfigHelper.h
//  foo_simplaylist_mac
//
//  Configuration persistence via fb2k::configStore
//

#pragma once
#include "../fb2k_sdk.h"
#include "ConfigDefaults.h"
#include "ConfigRead.h"
#include <cstring>
#include <exception>
#include <optional>
#include <string>
#include <utility>
#include <vector>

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
// A malformed kColumns or kCustomColumns, copied here before anything may replace it, and
// never read by the code except to see if the copy is already there.
static const char* const kColumnsCorrupt = "columns.corrupt";
static const char* const kCustomColumnsCorrupt = "custom_columns.corrupt";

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

// Album colors (experimental, P13 S1): a tint per album group from its cover (Core/ArtWash.h). 0 = off, 1 = on.
static const char* const kAlbumColors = "album_colors";

// Appearance page: colours and font sizes the user set (Core/AppearanceOverrides.h). Colours are 0xAARRGGBB in Display
// P3, one key per role and appearance, absent or 0 = the system colour. Font sizes are in points, absent or 0 = automatic.
// Index order is ColorRole / FontRole.
static const char* const kAppearanceColorMode = "appearance_color_mode";  // 0 = system, 1 = light, 2 = dark
static const char* const kColorBackgroundLight = "color_background_light";
static const char* const kColorTextLight = "color_text_light";
static const char* const kColorDimmedTextLight = "color_dimmed_text_light";
static const char* const kColorSelectionLight = "color_selection_light";
static const char* const kColorSelectedTextLight = "color_selected_text_light";
static const char* const kColorNowPlayingLight = "color_now_playing_light";
static const char* const kColorAlbumHeaderTextLight = "color_album_header_text_light";
static const char* const kColorColumnHeaderBackgroundLight = "color_column_header_background_light";
static const char* const kColorColumnHeaderTextLight = "color_column_header_text_light";
static const char* const kColorBackgroundDark = "color_background_dark";
static const char* const kColorTextDark = "color_text_dark";
static const char* const kColorDimmedTextDark = "color_dimmed_text_dark";
static const char* const kColorSelectionDark = "color_selection_dark";
static const char* const kColorSelectedTextDark = "color_selected_text_dark";
static const char* const kColorNowPlayingDark = "color_now_playing_dark";
static const char* const kColorAlbumHeaderTextDark = "color_album_header_text_dark";
static const char* const kColorColumnHeaderBackgroundDark = "color_column_header_background_dark";
static const char* const kColorColumnHeaderTextDark = "color_column_header_text_dark";
static const char* const kFontSizeTrackText = "font_size_track_text";
static const char* const kFontSizeAlbumHeader = "font_size_album_header";
static const char* const kFontSizeSubgroupHeader = "font_size_subgroup_header";
static const char* const kFontSizeColumnHeader = "font_size_column_header";
static const char* const kFontSizeDetails = "font_size_details";
// By role, in ColorRole / FontRole order.
static const char* const kAppearanceColorLight[] = {kColorBackgroundLight, kColorTextLight, kColorDimmedTextLight, kColorSelectionLight, kColorSelectedTextLight, kColorNowPlayingLight, kColorAlbumHeaderTextLight, kColorColumnHeaderBackgroundLight, kColorColumnHeaderTextLight};
static const char* const kAppearanceColorDark[] = {kColorBackgroundDark, kColorTextDark, kColorDimmedTextDark, kColorSelectionDark, kColorSelectedTextDark, kColorNowPlayingDark, kColorAlbumHeaderTextDark, kColorColumnHeaderBackgroundDark, kColorColumnHeaderTextDark};
static const char* const kAppearanceFontSize[] = {kFontSizeTrackText, kFontSizeAlbumHeader, kFontSizeSubgroupHeader, kFontSizeColumnHeader, kFontSizeDetails};

// Group header spacing: 0 = compact, 1 = normal, 2 = larger
// (matches kDefaultGroupHeaderSpacing below and the preferences popup)
static const char* const kGroupHeaderSpacing = "group_header_spacing";

// Inline header style only: empty rows between albums, 0 = close, 1, 2.
// Replaces Group Header Spacing there (the Inline header row is a plain row).
static const char* const kInlineAlbumSpacing = "inline_album_spacing";

// Display style (Core/DisplayStyle.h): 0 = List, 1 = Rows, 2 = Grid. A style this build can't draw reads as List.
static const char* const kDisplayStyle = "display_style";
// Rows' group headers: 1 = light, 0 = none; 2 = the Three Lines layout (no group headers)
static const char* const kRowsGroupHeaders = "rows_group_headers";
// Rows' Three Lines layout: the clickable rating stars. 0 = hidden, 1 = shown
static const char* const kRowsShowRating = "rows_show_rating";
// Grid's tile size: 0 = small, 1 = medium, 2 = large
static const char* const kGridTileSize = "grid_tile_size";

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

// The welcome sheet answered (p8-design P8-3, Z5): the sheet version answered, kWelcomeSheetVersion (1 for 2.0), absent
// until Skip or Done writes it (Core/WelcomeSheetPolicy.h, Integration/WelcomeCoordinator.mm).
static const char* const kWelcomeSeen = "welcome_seen";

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

// setConfigInt, then the same read back, pin and overlay included in a probe build: true only if the key now reads as
// value. A read that misses gives a default other than value, so a missing key never reads as written. For the writes
// that stop at the first one that doesn't take (the welcome sheet's, p8-design L8).
inline bool setConfigIntConfirmed(const char* key, int64_t value) {
    setConfigInt(key, value);
    return getConfigInt(key, value ^ 1) == value;
}

inline bool getConfigBool(const char* key, bool defaultValue) {
    return getConfigInt(key, defaultValue ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// NOTE: A stored empty string is indistinguishable from a missing key — both
// return defaultValue. To take a row away, use deleteConfigString.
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

// Takes the row away, rather than writing the empty string that used to stand in for that.
inline bool deleteConfigString(const char* key) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, "")) return true;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return false;
        store->deleteConfigString(getFullKey(key).c_str());
        return true;
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config delete error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config delete error for key: " << key;
    }
    return false;
}

// The keys under a domain, without kPrefix, as the accessors above take them. nullopt if the store
// can't answer: no store, or a throw. A list the host doesn't give is taken as empty, as the SDK
// doesn't say it means a failure. The SDK says the list holds the full names, and anything else is
// left out.
inline std::optional<std::vector<std::string>> listConfigKeysChecked(const char* domain) {
    std::vector<std::string> keys;
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return std::nullopt;
        fb2k::arrayRef listed = store->listDomainValues(getFullKey(domain).c_str(), true);
        if (!listed.is_valid()) return keys;
        const size_t prefixLength = std::strlen(kPrefix);
        for (size_t i = 0; i < listed->count(); i++) {
            fb2k::stringRef name;
            if (!(name &= listed->itemAt(i))) continue;
            const char* text = name->c_str();
            if (text == nullptr || std::strncmp(text, kPrefix, prefixLength) != 0) continue;
            keys.emplace_back(text + prefixLength);
        }
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config list error for domain: " << domain << ": " << e.what();
        return std::nullopt;
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config list error for domain: " << domain;
        return std::nullopt;
    }
    return keys;
}

// listConfigKeysChecked, empty if the store can't answer.
inline std::vector<std::string> listConfigKeys(const char* domain) {
    std::optional<std::vector<std::string>> keys = listConfigKeysChecked(domain);
    return keys ? std::move(*keys) : std::vector<std::string>();
}

// Suite keys every JL component shares (p7-design D210, 3.7: jl.browsing.enabled and the play router's owner record), under
// their full configStore name, with no kPrefix. In probe builds they go through the config overlay and its pin as
// SimPlaylist's own keys do, by that full name: the overlay holds SimPlaylist's keys without kPrefix, and none of those
// begins with "jl.", so the two can't meet. As getConfigString, a stored empty string reads as missing.
inline int64_t getSharedConfigInt(const char* key, int64_t defaultValue) {
#if SIMPLAYLIST_PROBE
    int64_t overlaid;
    if (spl_probe::configOverlayReadInt(key, &overlaid)) return overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) return store->getConfigInt(key, defaultValue);
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return defaultValue;
}

// No shared int writer: the switch, jl.browsing.enabled, was the only suite int this component wrote, and nothing writes it
// since P9-1 took Preferences' Browsing box out and P9-2 the welcome sheet's Browsing choice (D250).

inline std::string getSharedConfigString(const char* key, const char* defaultValue) {
    const std::string fallback = defaultValue ? defaultValue : "";
#if SIMPLAYLIST_PROBE
    std::string overlaid;
    if (spl_probe::configOverlayReadString(key, &overlaid)) return overlaid.empty() ? fallback : overlaid;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return fallback;
        fb2k::stringRef result = store->getConfigString(key, nullptr);
        if (!result.is_valid() || result.get_ptr() == nullptr) return fallback;
        const char* cstr = result->c_str();
        if (cstr != nullptr && cstr[0] != '\0') return std::string(cstr);
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config read error for key: " << key;
    }
    return fallback;
}

inline void setSharedConfigString(const char* key, const char* value) {
#if SIMPLAYLIST_PROBE
    if (spl_probe::configOverlayWriteString(key, value)) return;
#endif
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) store->setConfigString(key, value ? value : "");
    } catch (const std::exception& e) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key << ": " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Config write error for key: " << key;
    }
}

// A GUID as configStore's getConfigGUID and setConfigGUID keep one, as text: 8-4-4-4-12 hex digits, no braces. Missing,
// or text that isn't one GUID, reads as none; so does the null GUID, which is what getConfigGUID answers for either.
inline std::optional<GUID> getSharedConfigGuid(const char* key) {
    const std::string text = getSharedConfigString(key, "");
    if (text.size() != 36) return std::nullopt;
    const GUID guid = pfc::GUID_from_text(text.c_str());
    if (guid == pfc::guid_null) return std::nullopt;
    return guid;
}

inline void setSharedConfigGuid(const char* key, const GUID& value) {
    setSharedConfigString(key, pfc::print_guid(value).c_str());
}

// Default group presets JSON. The first two are P8's, unchanged (P9-D9); the third shows the album artist and groups by
// album and its album artist tag, or its folder without one (D356, P11-2, D359, D368; Core/GroupPreset.h's
// GroupPresetAlbumArtistName), and goes into stored lists once.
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
    },
    {
      "name": "Album artist - album / cover",
      "sorting_pattern": "%path_sort%",
      "header": {
        "pattern": "[%album artist% - ][%album%]",
        "display": "text"
      },
      "grouping_pattern": "[%album%]|$if2($meta(album artist),$directory_path(%path%))",
      "grouping_pattern_enabled": true,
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

} // namespace simplaylist_config
