#include "album_art/ITunes.h"
#include "common/Url.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

static constexpr std::size_t kMostRows = 200;                        // that it gives

std::string iTunesUrl(const TrackInfo& track) {
    return "https://itunes.apple.com/search?" +
           url::composeQuery({{"term", track.albumArtist + " " + track.album}, {"media", "music"}, {"entity", "album"}, {"limit", "10"}}, url::Allowed::FormValue);
}

std::vector<RemoteArtwork> iTunesArtwork(std::string_view reply) {
    std::vector<RemoteArtwork> out;
    const Json json = jsonObject(reply);
    for (const Json& album : arrayIn(json, "results")) {
        const auto given = textIn(album, "artworkUrl100");
        if (!given) continue;
        // The server makes any size that the name asks for. A link that isn't named that way is used as it is.
        const auto sized = [&given](std::string_view size) { return replacedText(*given, "100x100bb", size); };
        const std::string full = sized("1200x1200bb");
        const double size = full == *given ? 100 : 1200;
        RemoteArtwork artwork{.sourceId = kITunes.id, .sourceName = kITunes.name,
                              .thumbnailUrl = url::cleanLikeNSURL(sized("500x500bb")), .fullUrl = url::cleanLikeNSURL(full),
                              .largerUrls = largerLink(*given, sized("3000x3000bb")),
                              .resolution = {size, size}, .imageHash = {}, .variants = {},
                              .claim = {.id = idIn(album, "collectionId"), .artist = textIn(album, "artistName").value_or(""), .album = textIn(album, "collectionName").value_or(""),
                                        .year = yearIn(album, "releaseDate"), .trackCount = countIn(album, "trackCount")}};
        if (!isRepeated(out, artwork)) out.push_back(std::move(artwork));
    }
    return out;
}

std::string iTunesTracksUrl(std::string_view albumId) {
    return "https://itunes.apple.com/lookup?id=" + std::string(albumId) + "&entity=song&limit=" + std::to_string(kMostRows);
}

// Its trackCount isn't always true, so a list counts as whole if there was room for more.
TrackPage iTunesTracks(std::string_view reply) {
    TrackPage page;
    const Json json = jsonObject(reply);
    TrackList tracks;
    std::size_t rows = 0;
    for (const Json& row : arrayIn(json, "results")) {
        if (textIn(row, "wrapperType") != "track") continue;
        ++rows;
        if (textIn(row, "kind") != "song") continue;               // a video
        const Json* length = row.find("trackTimeMillis");
        tracks.push_back({.disc = std::max(countIn(row, "discNumber"), 1), .number = countIn(row, "trackNumber"), .title = textIn(row, "trackName").value_or(""),
                          .seconds = (length ? length->numberAsDouble().value_or(0) : 0) / 1000});
    }
    if (rows < kMostRows) page.tracks = std::move(tracks);
    return page;
}

JL_COMPONENT_END
