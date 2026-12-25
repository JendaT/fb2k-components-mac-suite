//
//  RecentPlay.h
//  foo_jl_scrobble_mac
//
//  One line of the recent tracks list (user.getRecentTracks)
//

#pragma once

#include "common/DateTime.h"
#include "common/Json.h"
#include "scrobble/Track.h"

JL_COMPONENT_BEGIN(scrobble)

struct RecentPlay {
    std::string name;
    std::string artist;
    std::optional<std::string> albumName;
    std::string imageUrl;                           // as Last.fm wrote it; empty: none
    std::string pageUrl;                            // the same
    std::optional<WallTime> playedAt;
    bool isNowPlaying = false;
};

/// An entry of user.getRecentTracks; nothing without a name
std::optional<RecentPlay> recentPlayFrom(const Json& entry);

/// The Now Playing line for the track being played. It has no image until the next refresh.
RecentPlay nowPlayingLine(const Track& track);

/// "now", "2m ago", "1h ago", "3d ago"; "Now Playing" also without a time
std::string relativeTimeText(const RecentPlay& play, WallTime now);

JL_COMPONENT_END
