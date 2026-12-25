#include "album_art/ITunes.h"
#include "common/Url.h"

#include <set>

JL_COMPONENT_BEGIN(album_art)

std::string iTunesUrl(const TrackInfo& track) {
    return "https://itunes.apple.com/search?" +
           url::composeQuery({{"term", track.albumArtist + " " + track.album}, {"media", "music"}, {"entity", "album"}, {"limit", "10"}}, url::Allowed::FormValue);
}

std::vector<RemoteArtwork> iTunesArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    std::set<std::string> seen;
    const Json json = jsonObject(reply);
    for (const Json& album : arrayIn(json, "results")) {
        const auto given = textIn(album, "artworkUrl100");
        if (!given) continue;
        // The server makes any size that the name asks for. A link that isn't named that way is used as it is.
        const auto sized = [&given](std::string_view size) { return replacedText(*given, "100x100bb", size); };
        const std::string full = sized("1200x1200bb");
        if (!seen.insert(full).second) continue;
        const double size = full == *given ? 100 : 1200;
        out.push_back({.sourceId = kITunes.id, .sourceName = kITunes.name,
                       .thumbnailUrl = url::cleanLikeNSURL(sized("500x500bb")), .fullUrl = url::cleanLikeNSURL(full),
                       .largerUrls = largerLink(*given, sized("3000x3000bb")),
                       .resolution = {size, size}, .imageHash = {}, .variants = {}});
    }
    return out;
}

JL_COMPONENT_END
