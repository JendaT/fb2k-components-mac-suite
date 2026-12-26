//
//  SettingsReader.h
//  foo_simplaylist_mac
//
//  The panel settings as the config has them: which key each is under, what an unknown stored value reads as, and the
//  single settings that menus and pages store. Whoever stores one tells the panels.
//
//  Unit tested in tests/SettingsReaderTests.cpp.
//

#pragma once

#include "DisplayStyle.h"
#include "DisplayStyleOptions.h"
#include "KindStyle.h"
#include "SearchElementPolicy.h"
#include "SimPlaylistSettings.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(simplaylist)

// The active preset's patterns, with the group pattern only while it's in effect.
struct GroupingPatterns {
    std::string header, subgroup, group;
};

// rowHeightOf gives the rows' height for a display size: 0 compact, 1 normal, 2 large.
SimPlaylistSettings readSettings(SettingsStore &store, GroupingPatterns patterns,
                                 const std::function<double(int64_t displaySize)> &rowHeightOf);

// The config key of a display style key write, without the prefix.
const char *configKeyOf(DisplayStyleKey key);
void storeDisplayStyleKeyWrite(SettingsStore &store, const DisplayStyleKeyWrite &write);

// display_style alone, as readSettings reads it.
DisplayStyle readDisplayStyle(SettingsStore &store);
// A kind's style key as panels read it (acceptedKindStyle): -1 "Same as Playlists", or 0-2; a missing or unknown value is
// the kind's default. Linked for anything but Search and Radio.
int64_t readKindStyle(SettingsStore &store, PlaylistKind kind);

// The jl_search element's two settings (S43, K2 and K5). Storing writes only another value than the one read, and says if
// it did.
SearchMode readSearchMode(SettingsStore &store);
bool storeSearchMode(SettingsStore &store, SearchMode mode);
bool readSearchSplitLocal(SettingsStore &store);
bool storeSearchSplitLocal(SettingsStore &store, bool split);

// The group column width, which isn't in the settings: see SimPlaylistSettings.h.
double readGroupColumnWidth(SettingsStore &store);
void storeGroupColumnWidth(SettingsStore &store, double width);
// Stores the album art size, and the group column width that fits it, starting from baseColumnWidth. During a slider drag
// that's the width from before the drag, so the column comes back with the art instead of staying at the widest the drag
// reached.
void storeAlbumArtSize(SettingsStore &store, int64_t size, double baseColumnWidth);
void storeAlbumColors(SettingsStore &store, bool on);

// What the policies for the whole host go by (fb2k/).
bool readKeepPlayingPlaylist(SettingsStore &store);
bool readSortLibrarySelection(SettingsStore &store);
std::string readLibrarySelectionSortPattern(SettingsStore &store);
// 0 leaves the host's replacement, 1 appends to the active playlist, 2 sends to a named one.
int64_t readFinderOpenBehavior(SettingsStore &store);
std::string readFinderOpenTarget(SettingsStore &store);

JL_COMPONENT_END
