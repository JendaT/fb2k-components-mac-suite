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

}  // namespace simplaylist
