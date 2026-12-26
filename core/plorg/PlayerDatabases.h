//
//  PlayerDatabases.h
//  foo_plorg
//
//  The playlists in the SQLite databases of the Strawberry and Vox players.
//  Those are live files of other programs: open them read-only.
//

#pragma once

#include "common/Log.h"
#include "common/Path.h"
#include "common/sqlite/Database.h"

#include <cstdint>
#include <functional>
#include <set>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct FoundPlaylist {
    std::string name;
    std::string folder;  // "Folder/Subfolder", empty: none
    std::vector<std::string> tracks;
};

// In the player's order, without those in `known`. Of the tracks only the local files, whose addresses are read as
// those of this style. An error: the playlists can't be read. What can't be used is left out and logged.
struct StrawberryPlaylists {
    std::vector<FoundPlaylist> playlists;
    int64_t known = 0;
};
Result<StrawberryPlaylists> strawberryPlaylists(Database &db, const std::set<std::string> &known, path::Style style, Log &log);

// Vox is a player for the Mac. Its unnamed playlists, all called "Playlist", are left out.
Status eachVoxPlaylist(Database &db, Log &log, const std::function<void(int64_t id, const std::string &name)> &each);
std::vector<std::string> voxTracks(Database &db, int64_t id);

JL_COMPONENT_END
