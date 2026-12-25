//
//  PrefsTracks.h
//  foo_simplaylist_mac
//
//  What the preferences pages read of foobar2000's playlists: a pattern's text for the track in focus, and the playlists
//  that Layout Lines offers. Main thread.
//

#pragma once

#include "../PrefsPages.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// For the active playlist's focused track, or its first. What there is to say if there is none.
std::string patternPreview(std::string_view pattern);

struct LinePlaylists {
    std::vector<LinePlaylist> playlists;
    std::optional<std::size_t> active;
};
LinePlaylists linePlaylists();

JL_COMPONENT_END
