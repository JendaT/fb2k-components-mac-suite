#include "SourceFixtures.h"
#include "album_art/OnlineSources.h"

using namespace fixtures;

namespace {

TEST(allInTheirOrder) {
    Bench b;
    std::string secret;
    const ArtworkSources sources = makeOnlineSources({.http = b.http, .executor = b.executor, .clock = b.clock,
                                                      .musicBrainz = std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, "test/1 (https://test.example)"),
                                                      .tidalCredentials = [&secret] { return TidalCredentials{"client", secret}; }, .region = [] { return "CZ"; }});
    std::string names;
    for (const auto& s : sources) names += std::string(s->id()) + "=" + s->name() + (s->configured() ? ";" : " off;");
    CHECK_EQ(names, "caa=Cover Art Archive;tidal=TIDAL off;itunes=iTunes;deezer=Deezer;");
    // The credentials may come later.
    secret = "secret";
    CHECK(sources[1]->configured());

    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    for (const auto& s : sources) s->search(track, Millis(35000), [](auto&&...) {});
    b.executor->runAll();
    std::string asked;
    for (const HttpRequest& r : b.http->requests()) asked += r.url.substr(0, r.url.find('/', 8)) + (header(r.headers, "User-Agent") == "test/1 (https://test.example)" ? " as test;" : ";");
    CHECK_EQ(asked, "https://musicbrainz.org as test;https://auth.tidal.com;https://itunes.apple.com;https://api.deezer.com;");
}

// The developer's keys count only without the suite's Tidal component.
TEST(tidalThroughTheSuite) {
    struct Suite final : ArtworkSource {
        const char* id() const override { return "suite"; }
        const char* name() const override { return "TIDAL"; }
        bool configured() const override { return false; }         // signed out
        void search(const TrackInfo&, Millis, Done) override {}
        void cancel() override {}
    };
    Bench b;
    bool installed = true;
    const OnlineServices services{.http = b.http, .executor = b.executor, .clock = b.clock, .musicBrainz = std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, "test/1"),
                                  .tidalCredentials = [] { return TidalCredentials{"client", "secret"}; },
                                  .suiteTidal = [&installed]() -> std::shared_ptr<ArtworkSource> { return installed ? std::make_shared<Suite>() : nullptr; }, .region = [] { return "CZ"; }};
    const auto ids = [&] {
        std::string s;
        for (const auto& source : makeOnlineSources(services)) s += std::string(source->id()) + " ";
        return s;
    };
    CHECK_EQ(ids(), "caa suite itunes deezer ");
    installed = false;
    CHECK_EQ(ids(), "caa tidal itunes deezer ");
}

// Of either kind of TIDAL's.
TEST(switchedOff) {
    Bench b;
    std::string off;
    const OnlineServices services{.http = b.http, .executor = b.executor, .clock = b.clock, .musicBrainz = std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, "test/1"),
                                  .tidalCredentials = [] { return TidalCredentials{"client", "secret"}; }, .region = [] { return "CZ"; }, .sourceOn = [&off](const std::string& id) { return off.find(id) == off.npos; }};
    const auto ids = [&] {
        std::string s;
        for (const auto& source : makeOnlineSources(services)) s += std::string(source->id()) + " ";
        return s;
    };
    CHECK_EQ(ids(), "caa tidal itunes deezer ");
    off = "tidal";                                                 // the next search asks again
    CHECK_EQ(ids(), "caa itunes deezer ");
    off = "caa itunes deezer";
    CHECK_EQ(ids(), "tidal ");
    off += " tidal";
    CHECK_EQ(ids(), "");
}

// Each search has its own sources, but MusicBrainz' one request a second counts for all, and TIDAL's token serves all.
TEST(whatTheSearchesShare) {
    Bench b;
    b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"access_token":"t"})"); });
    const OnlineServices services{.http = b.http, .executor = b.executor, .clock = b.clock, .musicBrainz = std::make_shared<MusicBrainz>(b.http, b.executor, b.clock, "test/1"),
                                  .tidalCredentials = [] { return TidalCredentials{"client", "secret"}; }, .region = [] { return "CZ"; }};
    const auto asked = [&](std::string_view host) { return std::ranges::count_if(b.http->requests(), [&](const HttpRequest& r) { return r.url.starts_with(host); }); };
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";
    std::vector<ArtworkSources> searches;
    for (int i = 0; i < 2; ++i) {
        searches.push_back(makeOnlineSources(services));
        for (const auto& s : searches.back()) s->search(track, Millis(35000), [](auto&&...) {});
        b.run();
    }
    CHECK_EQ(asked("https://auth.tidal.com"), 1);
    CHECK_EQ(asked("https://openapi.tidal.com"), 2);
    CHECK_EQ(asked("https://musicbrainz.org"), 1);
    b.run(Millis(1000));
    CHECK_EQ(asked("https://musicbrainz.org"), 2);
}

}  // namespace
