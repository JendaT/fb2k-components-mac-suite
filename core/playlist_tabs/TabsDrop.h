#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(playlist_tabs)

// Rows of a playlist. Any program can write this, and the playlist may have changed since: nothing in it is trusted.
struct DroppedRows {
    std::optional<std::uint64_t> playlist;                         // its index; none: the active one is meant
    std::vector<std::uint64_t> rows;                               // as sent; a negative number arrives as a huge one
};
struct DroppedTrack {
    std::string location;                                          // as foobar2000 writes it
    std::uint32_t subsong = 0;
};

// What a drag brings. If it's several things, the first in this order that holds any counts.
struct Drop {
    DroppedRows rows;
    std::vector<DroppedTrack> tracks;                              // on this Mac, added as they are
    std::vector<std::string> places;                               // files, folders and addresses, which foobar2000 has to read first
};

JL_COMPONENT_END
