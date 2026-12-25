#include "SourceFixtures.h"
#include "album_art/TidalArt.h"

using namespace fixtures;

namespace {

std::shared_ptr<TidalArt> make(Bench& b, TidalCredentials credentials = {"client", "s3cret:ž"}, std::string region = "CZ") {
    return std::make_shared<TidalArt>(b.http, b.executor, b.clock, std::make_shared<KeptTidalToken>(), [credentials] { return credentials; }, [region] { return region; });
}
TrackInfo track() {
    TrackInfo t;
    t.artist = t.albumArtist = t.album = "x";
    return t;
}

TEST(tokens) {
    checkParsed("tidal token", 18, [](std::string_view reply) {
        const auto token = tidalToken(reply);
        return token ? Json::object({{"token", Json::string(token->text)}, {"expiresIn", Json::number(token->expiresIn)}}) : Json();
    });
}
TEST(longestToken) {
    const auto accepted = [](std::size_t length) { return tidalToken(R"({"access_token":")" + std::string(length, 'a') + R"("})").has_value(); };
    CHECK(accepted(8192));
    CHECK(!accepted(8193));
}
TEST(albumIds) {
    checkParsed("tidal ids", 11, [](std::string_view reply) {
        Json out = Json::array();
        for (const std::string& id : tidalAlbumIds(reply)) out.push(Json::string(id));
        return out;
    });
}
TEST(artwork) { checkArtwork("tidal albums", 10, tidalArtwork); }
TEST(addresses) { checkUrls("tidal", [](const TrackInfo& t) { return tidalSearchUrl(t, "CZ"); }); }
TEST(searches) { checkSearches("tidal", 28, [](Bench& b) { return make(b); }); }

TEST(credentials) {
    Bench b;
    CHECK(make(b)->configured());
    CHECK(!make(b, {"client", ""})->configured());
    CHECK(!make(b, {"", "secret"})->configured());
    const auto outcome = std::make_shared<Outcome>();
    make(b, {"", "secret"})->search(track(), Millis(35000), into(outcome));
    CHECK(outcome->error && outcome->error->message == "TIDAL credentials not configured");
    CHECK_EQ(b.http->requests().size(), 0u);
}

TEST(countries) {
    const struct { const char *region, *asked; } cases[] = {{"CZ", "CZ"}, {"cz", "CZ"}, {"", "US"}, {"419", "US"}, {"C", "US"}};
    for (const auto& c : cases) {
        Bench b;
        b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"access_token":"t"})"); });
        const auto source = make(b, {"a", "b"}, c.region);
        source->search(track(), Millis(35000), [](auto&&...) {});
        b.run();
        CHECK_EQ(b.http->requests().back().url, std::string("https://openapi.tidal.com/v2/searchResults/x%20x?countryCode=") + c.asked + "&include=albums");
    }
}

// A token is used until a minute before its end, by the wall clock.
TEST(tokenRunsOut) {
    Bench b;
    b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"access_token":"t","expires_in":100})"); });
    const auto source = make(b);
    const auto tokensAsked = [&] {
        source->search(track(), Millis(35000), [](auto&&...) {});
        b.run();
        return std::ranges::count_if(b.http->requests(), [](const HttpRequest& r) { return r.method == "POST"; });
    };
    CHECK_EQ(tokensAsked(), 1);
    b.clock->advance(std::chrono::seconds(39));
    CHECK_EQ(tokensAsked(), 1);
    b.clock->advance(std::chrono::seconds(1));
    CHECK_EQ(tokensAsked(), 2);
    b.clock->sleep(std::chrono::seconds(40));
    CHECK_EQ(tokensAsked(), 3);
}

TEST(cancelInEachStep) {
    for (int step = 0; step < 3; ++step) {
        Bench b;
        int answered = 0;                                          // a request that was cancelled isn't
        b.http->setAnswer([&answered](const HttpRequest&) { ++answered; return FakeHttp::text(200, R"({"access_token":"t","included":[{"id":"1","type":"albums"}]})"); });
        const auto source = make(b);
        const auto outcome = std::make_shared<Outcome>();
        source->search(track(), Millis(35000), into(outcome));
        for (int i = 0; i < step; ++i) { b.executor->runAll(); b.http->deliver(); }
        b.executor->runAll();
        CHECK_EQ(b.http->waiting(), 1u);
        source->cancel();
        b.run();
        CHECK_EQ(outcome->calls, 0);
        CHECK_EQ(b.http->requests().size(), static_cast<std::size_t>(step + 1));
        CHECK_EQ(answered, step);
    }
}

TEST(cancelWithAKeptToken) {
    Bench b;
    b.http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, R"({"access_token":"t"})"); });
    const auto source = make(b);
    const auto outcome = std::make_shared<Outcome>();
    source->search(track(), Millis(35000), into(outcome));
    b.run();
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(b.http->requests().size(), 2u);
    source->search(track(), Millis(35000), into(outcome));
    source->cancel();
    b.run();
    CHECK_EQ(outcome->calls, 1);
    CHECK_EQ(b.http->requests().size(), 3u);
}

}  // namespace
