//
//  PlayingGuardDecision.h
//  foo_simplaylist_mac
//
//  What the playing-playlist guard makes of what the host reports: where the
//  current track plays from, where the next one will come from, and how many
//  playlists there are. Pure C++, unit tested in
//  tests/PlayingGuardDecisionTests.cpp. The guard itself is
//  Integration/PlayingPlaylistGuard.mm; see docs/playing-playlist-guard.md.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

struct PlayingGuardInput {
    bool hasLocation;        // get_playing_item_location found the playing track in a playlist
    size_t itemPlaylist;     // that playlist, when hasLocation
    size_t playingPlaylist;  // get_playing_playlist: where continuation goes
    size_t playlistCount;    // get_playlist_count
    // Browsing is on and continuation goes to Now Playing, the play router's role playlist (p7-design D217, K15: the
    // role's resolved owner, never a playlist that only carries the tag). A Play from the Browser points continuation
    // there before its track starts, which is no redirect to undo. The guard reads it only when the rest finds a target.
    bool playingIsNowPlaying = false;
};

// The playlist to point continuation back to, or nothing: no track playing from a
// playlist, continuation already goes where it plays from, that playlist's number
// is out of range, or continuation goes to Now Playing with Browsing on.
inline std::optional<size_t> playingGuardTarget(const PlayingGuardInput &in) {
    if (!in.hasLocation) return std::nullopt;
    if (in.playingPlaylist == in.itemPlaylist) return std::nullopt;
    if (in.itemPlaylist >= in.playlistCount) return std::nullopt;
    if (in.playingIsNowPlaying) return std::nullopt;
    return in.itemPlaylist;
}

JL_COMPONENT_END
