//
//  PlaylistIndex.h
//  foo_plorg
//
//  foobar2000's playlists-v2.0 folder: index.txt has a line "<UUID>:<name>"
//  for each playlist, whose tracks are in playlist-<UUID>.fplite.
//

#pragma once

#include "common/Base.h"

#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(plorg)

inline constexpr std::string_view kPlaylistsFolder = "playlists-v2.0";
inline constexpr std::string_view kIndexFile = "index.txt";

bool isPlaylistId(std::string_view s);  // 8-4-4-4-12 hex digits, either case

struct IndexLine {
    std::string_view id, name;
};
std::optional<IndexLine> parsedIndexLine(std::string_view line);

std::string tracksFile(std::string_view id);
std::string propertiesFile(std::string_view id);

// Text that was read from a file has lost one byte order mark already. Some of
// these files have two.
std::string_view withoutMark(std::string_view text);

JL_COMPONENT_END
