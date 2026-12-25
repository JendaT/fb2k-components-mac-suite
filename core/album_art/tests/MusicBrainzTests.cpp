#include "SourceFixtures.h"
#include "album_art/MusicBrainz.h"

using namespace fixtures;

namespace {

constexpr const char* kId = "01234567-89ab-cdef-0123-456789abcdef";
const std::string kFound = std::string(R"({"releases":[{"id":")") + kId + R"(","score":100}]})";

struct Found { int calls = 0; std::optional<std::string> id; std::optional<SourceError> error; };
struct Setup : Bench {
    std::shared_ptr<MusicBrainz> subject = std::make_shared<MusicBrainz>(http, executor, clock, "test/1");
    Setup() { http->setAnswer([](const HttpRequest&) { return FakeHttp::text(200, kFound); }); }

    std::shared_ptr<Found> lookup(std::string album, std::optional<std::string> id = {}) {
        TrackInfo t;
        t.artist = t.albumArtist = "Hakan Polat";
        t.album = std::move(album);
        t.releaseId = std::move(id);
        const auto found = std::make_shared<Found>();
        subject->lookup(t, [found](std::optional<std::string> i, std::optional<SourceError> e) { ++found->calls; found->id = std::move(i); found->error = std::move(e); });
        return found;
    }
    std::size_t asked() const { return http->requests().size(); }
};

TEST(replies) {
    checkParsed("musicbrainz", 13, [](std::string_view reply) {
        const auto id = musicBrainzReleaseId(reply);
        return id ? Json::string(*id) : Json();
    });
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
    CHECK_EQ(found->id.value_or(""), kId);
    CHECK_EQ(s.asked(), 0u);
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

// The bucket doesn't fill while the clock is behind. By the clock 30 seconds later the lookup goes out without a token.
TEST(clockSetBack) {
    Setup s;
    s.lookup("a");
    s.run();
    s.clock->setWall(s.clock->wall() - std::chrono::hours(1));
    const auto b = s.lookup("b");
    s.run(Millis(29000));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1100));
    CHECK_EQ(s.asked(), 2u);
    CHECK_EQ(b->calls, 1);
}

TEST(clockSetBackALittle) {
    Setup s;
    s.lookup("a");
    s.run();
    s.clock->setWall(s.clock->wall() - std::chrono::seconds(10));
    s.lookup("b");
    for (int i = 0; i < 10; ++i) s.run(Millis(1000));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 2u);
}

// The longest wait goes by the clock as well, so it moves along.
TEST(clockSetBackDuringTheWait) {
    Setup s;
    s.lookup("a");
    s.run();
    s.lookup("b");
    s.run();
    s.clock->setWall(s.clock->wall() - std::chrono::minutes(1));
    for (int i = 0; i < 60; ++i) s.run(Millis(1000));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 2u);
}

// A cancelled lookup that hasn't gone out isn't sent, but uses up its turn.
TEST(cancelWhileWaiting) {
    Setup s;
    s.lookup("a");
    s.run();
    const auto b = s.lookup("b");
    s.executor->runAll();
    s.subject->cancel();
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 1u);
    CHECK_EQ(b->calls, 0);
    const auto c = s.lookup("c");
    s.run(Millis(500));
    CHECK_EQ(c->calls, 0);
    s.run(Millis(500));
    CHECK_EQ(c->calls, 1);
    CHECK_EQ(s.asked(), 2u);
}

// A new lookup takes the cancel back also for one that still waits: it goes out, and the cancel, whose turn is after
// it, then stops it. The new one isn't affected.
TEST(cancelAndNewLookup) {
    Setup s;
    s.lookup("a");
    s.run();
    const auto b = s.lookup("b");
    s.executor->runAll();
    s.subject->cancel();
    const auto c = s.lookup("c");
    s.run(Millis(1000));
    CHECK_EQ(s.asked(), 2u);
    CHECK(b->calls == 1 && b->error && b->error->code == ArtworkError::ApiError);
    s.run(Millis(1000));
    CHECK_EQ(c->id.value_or(""), kId);
}

TEST(cancelWhileAsking) {
    Setup s;
    const auto a = s.lookup("a");
    s.executor->runAll();
    CHECK_EQ(s.http->waiting(), 1u);
    s.subject->cancel();
    s.run();
    CHECK_EQ(a->calls, 0);
}

TEST(goneWhileWaiting) {
    Setup s;
    s.lookup("a");
    const auto b = s.lookup("b");
    s.executor->runAll();
    s.subject.reset();
    s.run(Millis(5000));
    CHECK_EQ(s.asked(), 1u);
    CHECK_EQ(b->calls, 0);
}

}  // namespace
