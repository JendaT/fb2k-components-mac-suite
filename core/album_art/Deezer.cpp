#include "album_art/Deezer.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

// The query has its values in quotes, and no way to write one inside. Backslashes go too: a value that ends in one
// would escape the closing quote, and the rest would act as query operators.
static std::string inQuotes(std::string_view s) { return '"' + replacedText(replacedText(s, "\\", ""), "\"", "") + '"'; }

std::string deezerUrl(const TrackInfo& track) {
    return "https://api.deezer.com/search/album?" +
           url::composeQuery({{"q", "artist:" + inQuotes(track.albumArtist) + " album:" + inQuotes(track.album)}, {"limit", "10"}}, url::Allowed::FormValue);
}

std::string deezerWiderUrl(const TrackInfo& track) {
    return "https://api.deezer.com/search/album?" +
           url::composeQuery({{"q", inQuotes(track.albumArtist) + " " + inQuotes(track.album)}, {"limit", "10"}}, url::Allowed::FormValue);
}

std::vector<RemoteArtwork> deezerArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    const Json json = jsonObject(reply);
    for (const Json& album : arrayIn(json, "data")) {
        const auto full = textIn(album, "cover_xl");
        if (!full) continue;
        const auto medium = textIn(album, "cover_medium");
        const Json* artist = album.find("artist");
        RemoteArtwork artwork{.sourceId = kDeezer.id, .sourceName = kDeezer.name,
                              .thumbnailUrl = url::cleanLikeNSURL(medium.value_or(*full)), .fullUrl = url::cleanLikeNSURL(*full),
                              .largerUrls = largerLink(*full, replacedText(*full, "1000x1000", "1400x1400")),   // the largest that the server makes
                              .resolution = {1000, 1000}, .imageHash = {}, .variants = {},
                              .claim = {.id = idIn(album, "id"), .artist = artist ? textIn(*artist, "name").value_or("") : "",
                                        .album = textIn(album, "title").value_or(""), .trackCount = countIn(album, "nb_tracks")}};
        if (!isRepeated(out, artwork)) out.push_back(std::move(artwork));
    }
    return out;
}

std::string deezerTracksUrl(std::string_view albumId) { return "https://api.deezer.com/album/" + std::string(albumId) + "/tracks?limit=200"; }

TrackPage deezerTracks(std::string_view reply) {
    TrackPage page;
    const Json json = jsonObject(reply);
    const Json* data = json.find("data");
    if (!data || !data->asArray()) return page;
    page.tracks.emplace();
    for (const Json& t : *data->asArray()) {
        page.tracks->push_back({.disc = std::max(countIn(t, "disk_number"), 1), .number = countIn(t, "track_position"), .title = textIn(t, "title").value_or(""),
                                .seconds = static_cast<double>(countIn(t, "duration"))});
    }
    page.total = static_cast<std::size_t>(countIn(json, "total"));
    page.next = textIn(json, "next").value_or("");
    return page;
}

std::optional<SourceError> deezerRefusal(std::string_view reply) {
    constexpr int kQuota = 4;                                      // 50 requests in 5 seconds
    const Json json = jsonObject(reply);
    const Json* error = json.find("error");
    if (!error || !error->asObject()) return std::nullopt;
    const int code = countIn(*error, "code");
    if (code == kQuota) return SourceError{ArtworkError::RateLimited, std::string("Rate limited by ") + kDeezer.name};
    return SourceError{ArtworkError::ApiError, std::string(kDeezer.name) + " error: " + std::to_string(code)};
}

JL_COMPONENT_END
