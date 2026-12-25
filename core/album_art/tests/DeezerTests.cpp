#include "SourceFixtures.h"
#include "album_art/Deezer.h"
#include "common/Url.h"

using namespace fixtures;

namespace {

constexpr Millis kBudget{35000};

std::shared_ptr<AlbumSearchSource> make(Bench& b) { return std::make_shared<AlbumSearchSource>(kDeezer, b.http, b.executor, b.clock); }

TEST(replies) { checkArtwork("deezer", 10, deezerArtwork); }
TEST(addresses) { checkUrls("deezer", deezerUrl); }
TEST(searches) { checkSearches("deezer", 10, make); }

TEST(noOperatorsFromNames) {
    const auto query = [](std::string album) {
        TrackInfo t;
        t.artist = t.albumArtist = "A";
        t.album = std::move(album);
        const std::string url = deezerUrl(t);
        return url::parseQuery(url.substr(url.find('?') + 1)).front().second.value_or("");
    };
    CHECK_EQ(query("Album \"Deluxe\""), "artist:\"A\" album:\"Album Deluxe\"");
    CHECK_EQ(query("Album\\"), "artist:\"A\" album:\"Album\"");
    CHECK_EQ(query("\\\"\\"), "artist:\"A\" album:\"\"");
}

// What a source does with a cancel, whatever the service.
TEST(cancel) {
    Bench b;
    b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})"); });
    const auto source = make(b);
    TrackInfo track;
    track.artist = track.albumArtist = track.album = "x";

    const auto first = std::make_shared<Outcome>(), second = std::make_shared<Outcome>(), third = std::make_shared<Outcome>();
    source->search(track, kBudget, into(first));
    source->cancel();
    b.run();
    CHECK_EQ(first->calls, 0);

    // Also if the reply was there already
    source->search(track, kBudget, into(second));
    b.http->deliver();
    source->cancel();
    b.run();
    CHECK_EQ(second->calls, 0);

    // Cancelled and asked again before the first request has ended
    const auto fourth = std::make_shared<Outcome>();
    source->search(track, kBudget, into(third));
    source->cancel();
    source->search(track, kBudget, into(fourth));
    b.run();
    CHECK_EQ(third->calls, 0);
    CHECK_EQ(fourth->artwork.size(), 1u);
}

TEST(gone) {
    Bench b;
    auto source = make(b);
    TrackInfo track;
    track.artist = track.album = "x";
    const auto outcome = std::make_shared<Outcome>();
    source->search(track, kBudget, into(outcome));
    source.reset();
    b.run();
    CHECK_EQ(outcome->calls, 0);
}

}  // namespace
