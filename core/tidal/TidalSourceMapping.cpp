//
//  TidalSourceMapping.cpp
//

#include "tidal/TidalSourceMapping.h"

#include "common/Text.h"
#include "common/Url.h"
#include "tidal/BrowserLogic.h"
#include "tidal/CharacterSets.h"
#include "tidal/ReleaseDate.h"
#include "tidal/TextRules.h"
#include "tidal/URLUtils.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

using MediaTags = std::optional<std::vector<std::string>>;

static std::string yearOf(const std::optional<WallTime> &date) {
    if (!date) return {};
    const std::string year = std::to_string(calendarYear(*date));
    return year.size() < 4 ? std::string(4 - year.size(), '0') + year : year;
}

static std::string trackCount(std::int64_t n) { return n <= 0 ? std::string() : text::counted(n, "track", "tracks"); }

// Both with a middle dot between them, or the one that isn't empty.
static std::string joined(const std::string &a, const std::string &b) {
    return a.empty() || b.empty() ? a + b : a + " \xC2\xB7 " + b;
}

static bool isAtmos(const MediaTags &mediaTags) {
    return mediaTags && std::ranges::find(*mediaTags, "DOLBY_ATMOS") != mediaTags->end();
}

// The quality the browser's badge shows is hi-res.
static bool isShownHiRes(const OptionalText &audioQuality, const MediaTags &mediaTags) {
    const auto shown = displayQuality(audioQuality, mediaTags);
    return shown == "HI_RES_LOSSLESS" || shown == "HI_RES";
}

static std::string imageUrl(std::string path, int size) {
    std::ranges::replace(path, '-', '/');
    const std::string side = std::to_string(size);
    return "https://resources.tidal.com/images/" + path + "/" + side + "x" + side + ".jpg";
}

std::string artworkUrl(const OptionalText &imageId) {
    if (!imageId || imageId->empty() ||
        imageId->find_first_not_of("0123456789abcdefABCDEF-") != std::string::npos) {
        return {};
    }
    return imageUrl(*imageId, 320);
}

std::string coverUrl(std::string_view coverId, int size) {
    if (coverId.empty()) return {};
    for (std::size_t at = 0; at < coverId.size();) {
        const char32_t c = readCharacter(coverId, at);
        if (c != U'-' && !isAlphanumeric(c)) return {};
    }
    return url::cleanLikeNSURL(imageUrl(std::string(coverId), size)).value_or("");
}

std::string qualityBadge(const OptionalText &audioQuality, const MediaTags &mediaTags) {
    if (isAtmos(mediaTags)) return "ATMOS";
    return isShownHiRes(audioQuality, mediaTags) ? "HI-RES" : "";
}

std::string qualityBadgeNote(const OptionalText &audioQuality, const MediaTags &mediaTags) {
    if (!isAtmos(mediaTags)) return {};
    return isShownHiRes(audioQuality, mediaTags) ? "Dolby Atmos mix on TIDAL. Plays here in stereo, Hi-Res."
                                                 : "Dolby Atmos mix on TIDAL. Plays here in stereo.";
}

TidalEntityView entityViewForTrack(const Track &track) {
    TidalEntityView view;
    view.kind = ts_kind_track;
    view.id = track.id;
    if (!track.id.empty()) view.location = trackUrl(track.id);
    view.title = track.displayTitle();
    view.subtitle = track.artist.value_or("");
    view.detail = joined(track.album.value_or(""), yearOf(track.releaseDate));
    view.duration = static_cast<double>(track.duration);
    view.isrc = track.isrc.value_or("");
    view.badge = qualityBadge(track.audioQuality, track.mediaTags);
    view.badgeNote = qualityBadgeNote(track.audioQuality, track.mediaTags);
    view.artwork = artworkUrl(track.coverId);
    view.isExplicit = track.isExplicit;
    // The test playback uses.
    view.isUnavailable = !track.allowStreaming || !track.streamReady;
    return view;
}

TidalEntityView entityViewForAlbum(const Album &album) {
    TidalEntityView view;
    view.kind = ts_kind_album;
    view.id = album.id;
    view.title = album.title;
    view.subtitle = album.artist.value_or("");
    view.detail = joined(yearOf(album.releaseDate), trackCount(album.numberOfTracks));
    view.duration = static_cast<double>(album.duration);
    view.badge = qualityBadge(album.audioQuality, std::nullopt);
    view.artwork = artworkUrl(album.coverId);
    return view;
}

TidalEntityView entityViewForArtist(const Artist &artist) {
    TidalEntityView view;
    view.kind = ts_kind_artist;
    view.id = artist.id;
    view.title = artist.name;
    view.artwork = artworkUrl(artist.pictureId);
    return view;
}

TidalEntityView entityViewForPlaylist(const Playlist &playlist) {
    TidalEntityView view;
    view.kind = ts_kind_playlist;
    view.id = playlist.uuid;
    view.title = playlist.title;
    view.detail = trackCount(playlist.numberOfTracks);
    view.duration = static_cast<double>(playlist.duration);
    view.artwork = artworkUrl(playlist.coverId);
    return view;
}

static bool isSignedIn(bool hasSession, TidalRefresh lastRefresh) {
    return hasSession && lastRefresh != TidalRefresh::rejected;
}

ts_state sourceState(bool hasSession, TidalRefresh lastRefresh) {
    return isSignedIn(hasSession, lastRefresh) ? ts_state_ready : ts_state_signed_out;
}

TidalSourceStatus sourceStatus(const std::optional<Failure> &failure, bool hasSession, TidalRefresh lastRefresh) {
    if (!failure) return {};
    TidalSourceStatus out{.status = ts_status_failed, .message = failure->message};
    if (!failure->code) return out;
    switch (*failure->code) {
        case ErrorCode::NotAuthenticated:
        case ErrorCode::TokenRefreshFailed:
            if (!isSignedIn(hasSession, lastRefresh)) {
                out.status = ts_status_signed_out;
            } else if (lastRefresh == TidalRefresh::failed || *failure->code == ErrorCode::TokenRefreshFailed) {
                out.status = ts_status_offline;
            } else {
                out.shown = "TIDAL refused the sign-in";
            }
            break;
        case ErrorCode::InvalidGrant: out.status = ts_status_signed_out; break;
        case ErrorCode::NetworkFailure: out.status = failure->timedOut ? ts_status_timeout : ts_status_offline; break;
        case ErrorCode::RateLimited: out.status = ts_status_rate_limited; break;
        case ErrorCode::Cancelled: return {.status = ts_status_cancelled};
        case ErrorCode::NoRadio: out.shown = failure->message; break;
        default: break;
    }
    return out;
}

uint32_t sourceTotal(std::int64_t reported, std::size_t rows) {
    constexpr std::int64_t searchCountCeiling = 300;
    if (reported < static_cast<std::int64_t>(rows) || reported == searchCountCeiling || reported >= ts_total_unknown) {
        return ts_total_unknown;
    }
    return static_cast<uint32_t>(reported);
}

std::string resolveMessage(ts_status status) {
    switch (status) {
        case ts_status_signed_out: return "Sign in to TIDAL in Preferences";
        case ts_status_offline: return "TIDAL is offline";
        case ts_status_rate_limited: return "TIDAL is busy. Try again in a moment.";
        case ts_status_timeout: return "TIDAL isn't answering";
        default: return {};
    }
}

JL_COMPONENT_END
