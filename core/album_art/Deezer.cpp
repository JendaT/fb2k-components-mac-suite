#include "album_art/Deezer.h"
#include "common/Url.h"

#include <set>

JL_COMPONENT_BEGIN(album_art)

// The query has its values in quotes, and no way to write one inside. Backslashes go too: a value that ends in one
// would escape the closing quote, and the rest would act as query operators.
static std::string inQuotes(std::string_view s) { return '"' + replacedText(replacedText(s, "\\", ""), "\"", "") + '"'; }

std::string deezerUrl(const TrackInfo& track) {
    return "https://api.deezer.com/search/album?" +
           url::composeQuery({{"q", "artist:" + inQuotes(track.albumArtist) + " album:" + inQuotes(track.album)}, {"limit", "10"}}, url::Allowed::FormValue);
}

std::vector<RemoteArtwork> deezerArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    std::set<std::string> seen;
    const Json json = jsonObject(reply);
    for (const Json& album : arrayIn(json, "data")) {
        const auto full = textIn(album, "cover_xl");
        if (!full || !seen.insert(*full).second) continue;
        const auto medium = textIn(album, "cover_medium");
        out.push_back({.sourceId = kDeezer.id, .sourceName = kDeezer.name,
                       .thumbnailUrl = url::cleanLikeNSURL(medium.value_or(*full)), .fullUrl = url::cleanLikeNSURL(*full),
                       .largerUrls = largerLink(*full, replacedText(*full, "1000x1000", "1400x1400")),   // the largest that the server makes
                       .resolution = {1000, 1000}, .imageHash = {}, .variants = {}});
    }
    return out;
}

JL_COMPONENT_END
