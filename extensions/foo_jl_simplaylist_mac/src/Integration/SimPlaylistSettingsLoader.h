//
//  SimPlaylistSettingsLoader.h
//  foo_simplaylist_mac
//
//  Reads the panel settings from config. Main thread.
//

#pragma once

#include "../Core/SimPlaylistSettings.h"

namespace simplaylist {

SimPlaylistSettings loadSettings();

// That one field, for what a panel hears of it on the columns channel.
double loadGroupColumnWidth();

// Stores the album art size, and the group column width that fits it, starting from
// baseColumnWidth. During a slider drag that's the width from before the drag, so the column
// comes back with the art instead of staying at the widest the drag reached.
void saveAlbumArtSize(long size, double baseColumnWidth);

}  // namespace simplaylist
