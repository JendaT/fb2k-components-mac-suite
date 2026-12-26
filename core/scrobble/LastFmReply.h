//
//  LastFmReply.h
//  foo_jl_scrobble_mac
//
//  Parsing of Last.fm API replies. Handles the API's polymorphic quirks --
//  single items returned as objects instead of arrays, counts as strings,
//  optional @attr blocks. Every function is pure.
//

#pragma once

#include "scrobble/ChartItem.h"
#include "scrobble/Session.h"

JL_COMPONENT_BEGIN(scrobble)
namespace LastFmReply {

/// What came back, whatever the HTTP status was: Last.fm sends its error
/// codes with 4xx ones, as {"error": 9, "message": ...}. GNU FM sometimes
/// sends {"error": {"code": "16", "#text": ...}}.
struct Reply {
    enum class Kind {
        Answer,
        ApiError,                                   // errorCode and message are set
        NotJson,
        NotAnObject                                 // JSON, but a list
    } kind = Kind::NotJson;
    Json json;
    std::int64_t errorCode = 0;
    std::string message;
};
Reply decode(std::string_view body);

struct ScrobbleCounts {
    std::int64_t accepted = 0;
    std::int64_t ignored = 0;
};
/// track.scrobble: counts from scrobbles.@attr. Nothing without them: the
/// reply does not confirm that anything was scrobbled.
std::optional<ScrobbleCounts> scrobbleCounts(const Json& reply);

/// track.updateNowPlaying: whether the API confirmed the update
bool confirmsNowPlaying(const Json& reply);

/// auth.getToken: the request token
std::optional<std::string> token(const Json& reply);

/// auth.getSession: nothing without key and name
std::optional<Session> session(const Json& reply);

/// user.getInfo: account name
std::optional<std::string> username(const Json& reply);

/// user.getInfo: profile image URL, preferring extralarge over large, or ""
std::string userImageUrl(const Json& reply);

/// user.getRecentTracks: the entries, also when a single one comes as an object
Json::Array recentTracks(const Json& reply);

/// user.getRecentTracks: totalPages and total from @attr (0 if absent)
std::int64_t totalPages(const Json& reply);
std::int64_t totalTracks(const Json& reply);

/// Whether any of the entries is a real scrobble (not a now-playing entry)
bool containsActualScrobbles(std::span<const Json> entries);

/// user.getTopAlbums / getTopArtists / getTopTracks. rootKey/itemKey name the
/// nesting (e.g. "topalbums"/"album"). asArtists: each item's artist is its own name.
std::vector<ChartItem> topItems(const Json& reply, std::string_view rootKey, std::string_view itemKey, bool asArtists);

/// album.getInfo: best cover image URL, or ""
std::string albumImageUrl(const Json& reply);

struct TrackInfo {
    std::optional<std::string> albumName;
    std::string imageUrl;                           // empty: none
};
/// track.getInfo: album title and best cover image URL
TrackInfo trackInfo(const Json& reply);

} // namespace LastFmReply
JL_COMPONENT_END
