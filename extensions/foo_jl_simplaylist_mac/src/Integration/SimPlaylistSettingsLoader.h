//
//  SimPlaylistSettingsLoader.h
//  foo_simplaylist_mac
//
//  Reads the panel settings from config. Main thread.
//

#pragma once

#include "../Core/SimPlaylistSettings.h"

namespace simplaylist {

struct DisplayStyleKeyWrite;  // Core/DisplayStyleOptions.h

SimPlaylistSettings loadSettings();

// The Appearance page's colours and font sizes as stored, held to what the page offers. Part of loadSettings(); the page
// reads it to show what is set.
AppearanceOverrides loadAppearanceOverrides();

// The group column width, which isn't in the settings: see SimPlaylistSettings.h.
double loadGroupColumnWidth();

// Stores the album art size, and the group column width that fits it, starting from
// baseColumnWidth. During a slider drag that's the width from before the drag, so the column
// comes back with the art instead of staying at the widest the drag reached.
void saveAlbumArtSize(long size, double baseColumnWidth);

// Stores a display style key write (Core/DisplayStyleOptions.h) under the config key loadSettings() reads it from. The
// Display Style menu's choices and Preferences' Display Style box both store through here. The caller posts
// SettingsChanged.
void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &write);

// Stores album colors (experimental), on or off, under the key loadSettings() reads it from: the Display Style menu's
// toggle stores through here. The caller posts SettingsChanged.
void storeAlbumColors(bool on);

}  // namespace simplaylist
