//
//  OldOrganizer.h
//  foo_plorg
//
//  The files of the old foo_plorg and of foobar2000 on Windows: the tree in a
//  Columns UI theme, and the tracks of a playlist, whose Windows paths are
//  mapped to folders here, or stay as they are on Windows.
//

#pragma once

#include "common/Codec.h"
#include "common/Log.h"
#include "common/Path.h"

#include <map>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct TreeMarker {
    enum class Kind { Folder, FolderEnd, Playlist } kind = Kind::Folder;
    bool expanded = false;
    std::string name;  // of a playlist: without the folders
};
// "<F>E-name", "<P>0-name" and "</F>" between the other bytes of the theme. A
// theme can hold the tree more than once: it ends where its first folder comes
// again.
std::vector<TreeMarker> oldTreeMarkers(ByteView theme, Log &log);

struct FolderMapping {
    std::map<std::string, std::string> folders;  // by "A:" or "\\server\share"
    std::string fallback;                        // for relative paths; for other drives too, except on Windows
};
// The locations in a .fplite file, one per line. style: that of the mapped folders, and of the result.
std::vector<std::string> oldPlaylistTracks(std::string_view fplite, const FolderMapping &mapping, path::Style style, Log &log);

JL_COMPONENT_END
