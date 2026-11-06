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

}  // namespace simplaylist
