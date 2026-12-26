//
//  DeadbeefPlaylists.h
//  foo_plorg
//
//  The files of the DeaDBeeF player: the names of its playlists in "config",
//  and the tracks in "playlists/<number>.dbpl".
//

#pragma once

#include "common/Codec.h"
#include "common/Log.h"
#include "common/Path.h"

#include <cstdint>
#include <map>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// By number, from lines like "playlist.tab.00000 Name".
std::map<int64_t, std::string> deadbeefNames(std::string_view config);

// The local files among the tracks: those with an absolute path. path: for the log.
std::vector<std::string> deadbeefTracks(ByteView dbpl, const std::string &path, path::Style style, Log &log);

JL_COMPONENT_END
