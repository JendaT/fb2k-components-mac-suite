#include "SourceFixtures.h"
#include "album_art/MusicBrainz.h"

using namespace fixtures;

namespace {

constexpr const char* kId = "01234567-89ab-cdef-0123-456789abcdef";
const std::string kFound = std::string(R"({"releases":[{"id":")") + kId + R"(","score":100}]})";

struct Found { int calls = 0; std::vector<Release> releases; std::optional<SourceError> error; CancelToken cancel; };
struct Setup : Bench {
    std::shared_ptr<MusicBrainz> subject = std::make_shared<MusicBrainz>(http, executor, clock, "test/1");
    Setup() { http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, kFound); }); }

    std::shared_ptr<Found> lookup(std::string album, std::optional<std::string> id = {}, Millis budget = Millis(35000)) {
        TrackInfo t;
        t.artist = t.albumArtist = "Hakan Polat";
        t.album = std::move(album);
        t.releaseId = std::move(id);
        const auto found = std::make_shared<Found>();
        subject->lookup(t, budget, found->cancel, [found](std::vector<Release> r, std::optional<SourceError> e) { ++found->calls; found->releases = std::move(r); found->error = std::move(e); });
        return found;
    }
    std::size_t asked() const { return http->requests().size(); }
};

TEST(replies) {
    checkParsed("musicbrainz", 13, [](std::string_view reply) {
        Json out = Json::array();
        for (const Release& r : musicBrainzReleases(reply)) out.push(Json::string(r.id));
        return out;
    });
}
TEST(releaseGroups) {
    const auto releases = musicBrainzReleases(R"({"releases":[{"id":"a","release-group":{"id":"g"}},{"id":"b","release-group":[]},{"id":"c"}]})");
    CHECK_EQ(releases.size(), 3u);
    CHECK_EQ(releases.at(0).groupId.value_or("-"), "g");
    CHECK(!releases.at(1).groupId && !releases.at(2).groupId);
}
TEST(addresses) { checkUrls("musicbrainz", musicBrainzUrl); }

TEST(releaseIds) {
    CHECK(isReleaseId(kId));
    CHECK(isReleaseId("01234567-89AB-CDEF-0123-456789ABCDEF"));
    const std::string braces = std::string("{") + kId + "}", space = std::string(kId) + " ", path = std::string(kId) + "/../x";
    for (const std::string& s : {std::string(), braces, space, path, std::string("0123456789abcdef0123456789abcdef"), std::string("../../release/x"),
                                 std::string("+1234567-89ab-cdef-0123-456789abcdef"), std::string("01234567-89ab-cdef-0123-456789abcdeg"),
                                 std::string(kId) + std::string("\0x", 2)}) CHECK(!isReleaseId(s));
}

TEST(userAgent) {
    CHECK_EQ(musicBrainzUserAgent({}, {}), "foobar2000-albumart/1.0 (https://github.com/foo-plugins/foobar2000-components)");
    CHECK_EQ(musicBrainzUserAgent("foobar2000", "2.7"), "foobar2000/2.7 (https://github.com/foo-plugins/foobar2000-components)");
}

TEST(idFromTheTags) {
    Setup s;
    const auto found = s.lookup("", kId);
    CHECK_EQ(found->calls, 0);
    s.run();
    CHECK(found->releases.size() == 1 && found->releases[0].id == kId);
    CHECK_EQ(s.asked(), 0u);
    const auto cancelled = s.lookup("", kId);
    cancelled->cancel.cancel();
    s.run();
    CHECK_EQ(cancelled->calls, 0);
}

// Three at once go out one second apart, the first at once.
TEST(oneASecond) {
    Setup s;
    const auto a = s.lookup("a"), b = s.lookup("b"), c = s.lookup("c");
    s.run();
    CHECK_EQ(s.asked(), 1u);
    CHECK_EQ(a->calls, 1);
    s.run(Millis(999));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1));
    CHECK_EQ(s.asked(), 2u);
    CHECK_EQ(b->calls, 1);
    CHECK_EQ(c->calls, 0);
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 3u);
    CHECK_EQ(c->calls, 1);
    CHECK(s.http->requests()[2].url.find("%22c%22") != std::string::npos);
}

// The turns go by a clock that nobody sets.
TEST(clockSetBack) {
    Setup s;
    s.lookup("a");
    s.lookup("b");
    s.run();
    s.clock->setWall(s.clock->wall() - std::chrono::hours(1));
    s.lookup("c");
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 2u);
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 3u);
}

// Only that one, which uses up no turn, whoever asks next.
TEST(cancelWhileWaiting) {
    Setup s;
    s.lookup("a");
    const auto b = s.lookup("b"), c = s.lookup("c");
    s.run();
    b->cancel.cancel();
    const auto d = s.lookup("d");
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 2u);
    CHECK_EQ(c->calls, 1);
    s.run(Millis(1000));
    CHECK_EQ(d->calls, 1);
    CHECK_EQ(b->calls, 0);
    CHECK_EQ(s.asked(), 3u);
}

TEST(cancelWhileAsking) {
    for (const bool answered : {false, true}) {                    // the reply only waits for the main thread
        Setup s;
        const auto a = s.lookup("a");
        CHECK_EQ(s.http->waiting(), 1u);
        if (answered) s.http->deliver();
        a->cancel.cancel();
        s.run();
        CHECK_EQ(a->calls, 0);
    }
}

TEST(askedAgainWhileBusy) {
    Setup s;
    int busy = 2;
    s.http->setAnswer([&busy](const HttpRequest&) { return busy-- > 0 ? HttpResponse{.status = 503} : FakeHttp::text(200, kFound); });
    const auto a = s.lookup("a");
    s.run(Millis(1999));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1));
    CHECK_EQ(s.asked(), 2u);
    s.run(Millis(4999));
    CHECK_EQ(a->calls, 0);
    s.run(Millis(1));
    CHECK_EQ(a->calls, 1);
    CHECK(a->releases.size() == 1 && !a->error);
    CHECK_EQ(s.http->requests()[2].url, s.http->requests()[0].url);
}

// A repeat waits for its turn like the others.
TEST(repeatsKeepTheirDistance) {
    Setup s;
    s.http->setAnswer([](const HttpRequest& r) { return r.url.find("%22a%22") != std::string::npos ? HttpResponse{.status = 503} : FakeHttp::text(200, kFound); });
    s.lookup("a");
    s.run(Millis(1500));
    s.lookup("b");
    s.run(Millis(500));
    CHECK_EQ(s.asked(), 2u);
    s.run(Millis(499));
    CHECK_EQ(s.asked(), 2u);
    s.run(Millis(1));
    CHECK_EQ(s.asked(), 3u);
}

TEST(busyToTheEnd) {
    Setup s;
    s.http->setAnswer([](const HttpRequest&) { return HttpResponse{.status = 503}; });
    const auto a = s.lookup("a"), hasty = s.lookup("b", {}, Millis(2500));
    s.run(Millis(1000));
    CHECK_EQ(hasty->calls, 1);                                     // no time for another
    for (int i = 0; i < 16; ++i) s.run(Millis(1000));
    CHECK_EQ(s.asked(), 5u);
    CHECK_EQ(a->calls, 1);
    CHECK(a->error && a->error->code == ArtworkError::RateLimited);
    CHECK_EQ(a->error ? a->error->service : "", "MusicBrainz");
}

TEST(goneWhileWaiting) {
    Setup s;
    s.lookup("a");
    const auto b = s.lookup("b");
    s.subject.reset();
    s.run(Millis(5000));
    CHECK_EQ(s.asked(), 1u);
    CHECK_EQ(b->calls, 0);
}

TEST(claims) {
    const auto releases = musicBrainzReleases(R"({"releases":[{"id":"a","title":"Bookends","date":"1968-04-03","track-count":14,"artist-credit":[{"name":"Simon","joinphrase":" & "},{"name":"Garfunkel"}]},{"id":"b"}]})");
    CHECK_EQ(releases.at(0).artist, "Simon & Garfunkel");
    CHECK_EQ(releases.at(0).album, "Bookends");
    CHECK(releases.at(0).year == 1968 && releases.at(0).trackCount == 14);
    CHECK(releases.at(1).artist.empty() && releases.at(1).year == 0);
}

TEST(trackLists) {
    Setup s;
    s.http->setAnswer([](const HttpRequest& r) {
        return r.url.find("?query=") != std::string::npos ? FakeHttp::text(200, kFound) :
               FakeHttp::text(200, R"({"media":[{"position":1,"tracks":[{"position":1,"title":"One","length":61500},{"position":2,"title":"Two","length":null}]},{"position":2,"tracks":[{"position":1,"title":"Three","length":1000}]}]})");
    });
    s.lookup("a");
    std::optional<TrackList> got;
    s.subject->tracks(kId, Millis(35000), {}, [&got](std::optional<TrackList> t, std::optional<SourceError> e) { got = std::move(t); CHECK(!e); });
    s.run(Millis(999));
    CHECK_EQ(s.asked(), 1u);                                       // the same one request a second
    s.run(Millis(1));
    CHECK_EQ(s.http->requests().back().url, std::string("https://musicbrainz.org/ws/2/release/") + kId + "?inc=recordings&fmt=json");
    CHECK(got && got->size() == 3);
    CHECK(got->at(0).seconds == 61.5 && got->at(1).seconds == 0 && got->at(2).disc == 2 && got->at(2).title == "Three");
    CHECK(!musicBrainzTracks("{}"));

    s.http->setAnswer([](const HttpRequest&) { return HttpResponse{.status = 404}; });
    std::optional<SourceError> error;
    s.subject->tracks(kId, Millis(35000), {}, [&error](std::optional<TrackList> t, std::optional<SourceError> e) { CHECK(!t); error = std::move(e); });
    s.run(Millis(1000));
    CHECK(error && error->service == "MusicBrainz");
}

}  // namespace
