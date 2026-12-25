#include "scrobble/LastFmRequest.h"

#include "common/Codec.h"
#include "common/Url.h"
#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)
namespace LastFmRequest {

std::string signature(const Params& params, std::string_view secret) {
    std::string base;
    for (const auto& [key, value] : params) {
        if (key == "format" || key == "callback") continue;
        base += key;
        base += value;
    }
    base += secret;
    return hexLower(md5(ByteView(reinterpret_cast<const std::uint8_t*>(base.data()), base.size())));
}

std::string encode(std::string_view s) {
    return url::encode(s, url::Allowed::Query, "&=+#");
}

std::string formBody(const Params& params) {
    std::string body;
    for (const auto& [key, value] : params) {
        if (!body.empty()) body += '&';
        body += encode(key) + "=" + encode(value);
    }
    return body;
}

static void addOptionalFields(Params& params, const Track& track, const std::string& suffix) {
    if (track.album && !track.album->empty()) params["album" + suffix] = *track.album;
    if (track.albumArtist && !track.albumArtist->empty()) params["albumArtist" + suffix] = *track.albumArtist;
    if (track.duration > 0) params["duration" + suffix] = std::to_string(track.duration);
    if (track.trackNumber > 0) params["trackNumber" + suffix] = std::to_string(track.trackNumber);
}

Params nowPlaying(const Track& track, const std::string& sessionKey) {
    Params params{{"method", LastFm::kMethodNowPlaying}, {"sk", sessionKey}, {"artist", track.artist}, {"track", track.title}};
    addOptionalFields(params, track, "");
    return params;
}

Params scrobble(std::span<const Track> tracks, const std::string& sessionKey) {
    Params params{{"method", LastFm::kMethodScrobble}, {"sk", sessionKey}};
    for (std::size_t i = 0; i < tracks.size(); i++) {
        const Track& track = tracks[i];
        const std::string suffix = "[" + std::to_string(i) + "]";
        params["artist" + suffix] = track.artist;
        params["track" + suffix] = track.title;
        params["timestamp" + suffix] = std::to_string(track.timestamp);
        addOptionalFields(params, track, suffix);
    }
    return params;
}

} // namespace LastFmRequest
JL_COMPONENT_END
