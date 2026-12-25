#include "SourceFixtures.h"
#include "album_art/OnlineSources.h"

using namespace fixtures;

namespace {

TEST(allInTheirOrder) {
    Bench b;
    std::string secret;
    const ArtworkSources sources = makeOnlineSources({.http = b.http, .executor = b.executor, .clock = b.clock, .musicBrainzUserAgent = "test/1 (https://test.example)",
                                                      .tidalCredentials = [&secret] { return TidalCredentials{"client", secret}; }, .region = [] { return "CZ"; }});
    std::string names;
    for (const auto& s : sources) names += std::string(s->id()) + "=" + s->name() + (s->configured() ? ";" : " off;");
    CHECK_EQ(names, "caa=Cover Art Archive;itunes=iTunes;deezer=Deezer;tidal=TIDAL off;");
    // The credentials may come later.
    secret = "secret";
    CHECK(sources.back()->configured());

    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    for (const auto& s : sources) s->search(track, [](auto&&...) {});
    b.executor->runAll();
    std::string asked;
    for (const HttpRequest& r : b.http->requests()) asked += r.url.substr(0, r.url.find('/', 8)) + (header(r.headers, "User-Agent") == "test/1 (https://test.example)" ? " as test;" : ";");
    CHECK_EQ(asked, "https://itunes.apple.com;https://api.deezer.com;https://auth.tidal.com;https://musicbrainz.org as test;");
}

}  // namespace
