//
//  SimPlaylistSettingsLoader.h
//  foo_simplaylist_mac
//
//  Reads the panel settings from config. Main thread.
//

#pragma once

#include "simplaylist/DisplayStyle.h"
#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../Core/CoreNames.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)
struct DisplayStyleKeyWrite;  // core/simplaylist/DisplayStyleOptions.h
struct GroupingPatterns;      // core/simplaylist/SettingsReader.h
enum class PlaylistKind;      // core/simplaylist/KindStyle.h
JL_COMPONENT_END

namespace simplaylist {

// The chosen preset's.
GroupingPatterns activeGroupingPatterns();
SimPlaylistSettings loadSettings();

// The group column width, which isn't in the settings: see SimPlaylistSettings.h.
double loadGroupColumnWidth();

// Stores the album art size, and the group column width that fits it, starting from
// baseColumnWidth. During a slider drag that's the width from before the drag, so the column
// comes back with the art instead of staying at the widest the drag reached.
void saveAlbumArtSize(long size, double baseColumnWidth);

// Stores a display style key write (core/simplaylist/DisplayStyleOptions.h) under the config key loadSettings() reads it from, or for
// a kind's style the key its panels read (linked_display_style, search_display_style). The Display Style menu's choices,
// Preferences' Display Style box and the search strip's icons all store through here. The caller posts SettingsChanged.
void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &write);

// A kind's style key as panels read it (core/simplaylist/KindStyle.h's acceptedKindStyle): -1 "Same as Playlists", or 0-2; a missing
// or unknown value is the kind's default. Linked for anything but Search. For Preferences' pop-ups and the search strip's
// icons, which read when they show or refresh; panels read through Integration/PlaylistKindsService.h, which counts.
int64_t loadKindStyle(PlaylistKind kind);

// display_style alone, as loadSettings() reads it.
DisplayStyle loadDisplayStyle();

// Stores album colors (experimental), on or off, under the key loadSettings() reads it from: the Display Style menu's
// toggle stores through here. The caller posts SettingsChanged.
void storeAlbumColors(bool on);

// The jl_search element's two settings (S43, K2 and K5), which the search strip's right-click menu and Preferences both
// change: the search mode, and Local split into Library and Elsewhere. Each store writes only a value other than the one
// read, and posts SettingsChanged then, so every jl_search element and an open Preferences page follow.
SearchMode loadSearchMode();
void storeSearchMode(SearchMode mode);
bool loadSearchSplitLocal();
void storeSearchSplitLocal(bool split);

}  // namespace simplaylist
