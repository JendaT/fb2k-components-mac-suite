#include "SourceFixtures.h"
#include "album_art/ITunes.h"

using namespace fixtures;

namespace {

TEST(replies) { checkArtwork("itunes", 13, iTunesArtwork); }
TEST(addresses) { checkUrls("itunes", iTunesUrl); }
TEST(searches) { checkSearches("itunes", 10, [](Bench& b) { return std::make_shared<AlbumSearchSource>(kITunes, b.http, b.executor, b.clock); }); }

TEST(claims) {
    const auto artwork = iTunesArtwork(R"({"results":[{"collectionId":1065975633,"artistName":"Pink Floyd","collectionName":"The Wall","trackCount":27,"releaseDate":"1979-11-30T08:00:00Z",
        "artworkUrl100":"https://img.example/100x100bb.jpg"}]})");
    CHECK(artwork.at(0).claim == (AlbumClaim{.id = "1065975633", .artist = "Pink Floyd", .album = "The Wall", .year = 1979, .trackCount = 27}));
}

std::string rows(int songs, const std::string& more = {}) {
    std::string out = R"({"results":[{"wrapperType":"collection"})" + more;
    for (int i = 1; i <= songs; ++i) out += R"(,{"wrapperType":"track","kind":"song","trackName":"t","trackNumber":)" + std::to_string(i) + R"(,"discNumber":2,"trackTimeMillis":61500})";
    return out + "]}";
}

TEST(trackLists) {
    const auto tracks = iTunesTracks(rows(26, R"(,{"wrapperType":"track","kind":"music-video","trackNumber":27})")).tracks;
    CHECK_EQ(tracks->size(), 26u);
    CHECK(tracks->at(25).number == 26 && tracks->at(25).disc == 2 && tracks->at(25).seconds == 61.5);
    CHECK_EQ(iTunesTracks(rows(199)).tracks->size(), 199u);
    CHECK(!iTunesTracks(rows(200)).tracks);                        // there may be more
    CHECK_EQ(iTunesTracksUrl("5"), "https://itunes.apple.com/lookup?id=5&entity=song&limit=200");
}

}  // namespace
