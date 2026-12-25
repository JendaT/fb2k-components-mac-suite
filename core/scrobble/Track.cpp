#include "scrobble/Track.h"

#include "common/Codec.h"
#include "common/Text.h"
#include "scrobble/ScrobbleRules.h"

JL_COMPONENT_BEGIN(scrobble)

bool Track::isValid(std::int64_t nowSeconds) const {
    if (artist.empty() || text::utf16Length(artist) > ScrobbleRules::kMaxArtistLength) return false;
    if (title.empty() || text::utf16Length(title) > ScrobbleRules::kMaxTitleLength) return false;
    if (!ScrobbleRules::isTrackLongEnough(static_cast<double>(duration))) return false;
    return ScrobbleRules::isValidTimestamp(timestamp, nowSeconds);
}

std::string Track::deduplicationKey() const {
    return artist + "|" + title + "|" + std::to_string(timestamp);
}

std::string Track::displayText() const {
    return (artist.empty() ? "?" : artist) + " - " + (title.empty() ? "?" : title);
}

Track makeTrack(std::string artist, std::string title, std::int64_t duration, WallTime now) {
    Track track;
    track.artist = std::move(artist);
    track.title = std::move(title);
    track.duration = duration;
    track.timestamp = std::chrono::duration_cast<std::chrono::seconds>(now.time_since_epoch()).count();
    track.submissionId = Uuid::random().text(true);
    return track;
}

JL_COMPONENT_END
