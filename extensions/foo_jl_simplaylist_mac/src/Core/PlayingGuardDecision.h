//
//  PlayingGuardDecision.h
//  foo_simplaylist_mac
//
//  What the playing-playlist guard makes of what the host reports: where the
//  current track plays from, where the next one will come from, and how many
//  playlists there are. Pure C++, unit tested in
//  Tests/PlayingGuardDecisionTests.cpp. The guard itself is
//  Integration/PlayingPlaylistGuard.mm; see docs/playing-playlist-guard.md.
//

#pragma once

#include <cstddef>
#include <optional>

namespace simplaylist {

struct PlayingGuardInput {
    bool hasLocation;        // get_playing_item_location found the playing track in a playlist
    size_t itemPlaylist;     // that playlist, when hasLocation
    size_t playingPlaylist;  // get_playing_playlist: where continuation goes
    size_t playlistCount;    // get_playlist_count
};

// The playlist to point continuation back to, or nothing: no track playing from a
// playlist, continuation already goes where it plays from, or that playlist's number
// is out of range.
inline std::optional<size_t> playingGuardTarget(const PlayingGuardInput &in) {
    if (!in.hasLocation) return std::nullopt;
    if (in.playingPlaylist == in.itemPlaylist) return std::nullopt;
    if (in.itemPlaylist >= in.playlistCount) return std::nullopt;
    return in.itemPlaylist;
}

}  // namespace simplaylist
