#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(playlist_tabs)

// Rows dragged from SimPlaylist. Another program could write them too, so check every number before using it.
struct DroppedRows {
    std::optional<std::uint64_t> playlist;                         // its index; nullopt means the active playlist
    std::vector<std::uint64_t> rows;                               // unchecked: they may be past the end of the playlist
};
struct DroppedTrack {
    std::string location;                                          // a foobar2000 path, such as file:///a.mp3
    std::uint32_t subsong = 0;
};

// What was dropped. Only the first of these lists that isn't empty is used.
struct Drop {
    DroppedRows rows;
    std::vector<DroppedTrack> tracks;                              // local tracks, added directly
    std::vector<std::string> places;                               // files, folders and URLs, which foobar2000 has to read first
};

JL_COMPONENT_END
