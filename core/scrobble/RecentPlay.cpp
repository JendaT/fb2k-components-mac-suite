#include "scrobble/RecentPlay.h"

#include "scrobble/ChartItem.h"
#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)

std::optional<RecentPlay> recentPlayFrom(const Json& entry) {
    RecentPlay play;
    play.name = textIn(entry, "name").value_or("");
    if (play.name.empty()) return std::nullopt;

    // {"artist": {"#text": "...", "mbid": "..."}}
    play.artist = textOrMember(entry.find("artist"), "#text").value_or("");
    play.albumName = textOrMember(entry.find("album"), "#text");
    play.imageUrl = bestImageUrl(entry.find("image"));
    play.pageUrl = textIn(entry, "url").value_or("");

    const Json* attr = entry.find("@attr");
    if (attr && attr->find("nowplaying")) {
        play.isNowPlaying = true;
    } else if (const Json* date = entry.find("date")) {
        const double seconds = num::leadingDouble(textIn(*date, "uts").value_or(""));
        if (seconds > 0) play.playedAt = fromUnixSeconds(seconds);
    }
    return play;
}

RecentPlay nowPlayingLine(const Track& track) {
    RecentPlay play;
    play.name = track.title;
    play.artist = track.artist;
    play.albumName = track.album;
    play.isNowPlaying = true;
    return play;
}

std::string relativeTimeText(const RecentPlay& play, WallTime now) {
    using namespace std::chrono;
    if (play.isNowPlaying || !play.playedAt) return "Now Playing";

    const auto elapsed = now - *play.playedAt;
    if (elapsed < minutes(1)) return "now";
    if (elapsed < hours(1)) return std::to_string(elapsed / minutes(1)) + "m ago";
    if (elapsed < hours(24)) return std::to_string(elapsed / hours(1)) + "h ago";
    return std::to_string(elapsed / hours(24)) + "d ago";
}

JL_COMPONENT_END
