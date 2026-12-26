#include "SourceFixtures.h"
#include "album_art/Deezer.h"
#include "album_art/Retry.h"

using namespace fixtures;

namespace {

SourceReply reply(int status, std::optional<Millis> retryAfter = {}) { return {.error = std::nullopt, .status = status, .body = {}, .retryAfter = retryAfter}; }
SourceReply broken(ArtworkError code) { return {.error = SourceError{code, ""}, .body = {}}; }

TEST(whatIsAskedAgain) {
    const auto again = [](const SourceReply& r) { return Retry().next(r, Millis(35000)).has_value(); };
    CHECK(again(reply(429)));
    CHECK(again(reply(503)));
    CHECK(again(broken(ArtworkError::Timeout)));
    for (const int status : {200, 204, 401, 404, 500, 502}) CHECK(!again(reply(status)));
    for (const ArtworkError code : {ArtworkError::NetworkUnavailable, ArtworkError::ApiError}) CHECK(!again(broken(code)));
}

TEST(fiveTimes) {
    Retry retry;
    std::string waits;
    while (const auto wait = retry.next(reply(503), Millis(90000))) waits += std::to_string(wait->count()) + " ";
    CHECK_EQ(waits, "2000 3000 5000 8000 10000 ");
}

TEST(asTheServerWishes) {
    const auto wait = [](Millis asked, Millis left = Millis(90000)) { return Retry().next(reply(429, asked), left).value_or(Millis(-1)).count(); };
    CHECK_EQ(wait(Millis(7000)), 7000);
    CHECK_EQ(wait(Millis(1000)), 2000);                            // no sooner than by itself
    CHECK_EQ(wait(Millis(30000)), 30000);
    CHECK_EQ(wait(Millis(31000)), -1);
    CHECK_EQ(wait(Millis(7000), Millis(7001)), 7000);
    CHECK_EQ(wait(Millis(7000), Millis(7000)), -1);                // longer than what is left
    CHECK(!Retry().next(reply(503), Millis(2000)));
}

TEST(retryAfter) {
    const auto read = [](std::string value) { return sourceReply(HttpResponse{.status = 503, .headers = {{"retry-after", std::move(value)}}}).retryAfter.value_or(Millis(-1)).count(); };
    CHECK_EQ(read("5"), 5000);
    CHECK_EQ(read("0"), 0);
    CHECK_EQ(read("18446744073709551615"), 86400000);
    for (const char* other : {"", "-1", "2.5", "Fri, 25 Dec 2026 20:00:00 GMT"}) CHECK_EQ(read(other), -1);
}

// Through a source
struct Search : Bench {
    std::shared_ptr<AlbumSearchSource> source = std::make_shared<AlbumSearchSource>(kDeezer, http, executor, clock);
    std::shared_ptr<Outcome> outcome = std::make_shared<Outcome>();
    explicit Search(Millis budget = Millis(35000)) {
        TrackInfo track;
        track.artist = track.albumArtist = track.album = "x";
        source->search(track, budget, into(outcome));
    }
    std::size_t asked() const { return http->requests().size(); }
};

TEST(answeredInTheEnd) {
    Search s;
    int busy = 2;
    s.http->setAnswer([&busy](const HttpRequest&) -> Result<HttpResponse> {
        if (busy-- == 2) return Error{ErrorKind::Timeout, 0, ""};
        if (busy == 0) return HttpResponse{.status = 429};
        return FakeHttp::text(200, R"({"data":[{"cover_xl":"https://img.example/a.jpg"}]})");
    });
    s.run(Millis(1999));
    CHECK_EQ(s.asked(), 1u);
    s.run(Millis(1));
    CHECK_EQ(s.asked(), 2u);
    s.run(Millis(3000));
    CHECK_EQ(s.asked(), 3u);
    CHECK_EQ(s.outcome->calls, 1);
    CHECK_EQ(s.outcome->artwork.size(), 1u);
    CHECK(!s.outcome->error);
    s.run(Millis(60000));
    CHECK_EQ(s.outcome->calls, 1);
}

TEST(busyToTheEnd) {
    Search s;
    s.http->setAnswer([](const HttpRequest&) { return HttpResponse{.status = 503}; });
    for (const int wait : {2000, 3000, 5000, 8000, 10000}) {
        CHECK_EQ(s.outcome->calls, 0);
        s.run(Millis(wait));
    }
    CHECK_EQ(s.asked(), 6u);
    CHECK(s.outcome->calls == 1 && s.outcome->error && s.outcome->error->code == ArtworkError::RateLimited);

    Search asksForTooMuch(Millis(20000));
    asksForTooMuch.http->setAnswer([](const HttpRequest&) { return HttpResponse{.status = 429, .headers = {{"Retry-After", "25"}}}; });
    asksForTooMuch.run();
    CHECK(asksForTooMuch.outcome->error && asksForTooMuch.outcome->error->code == ArtworkError::RateLimited);
}

TEST(cancelledWhileItWaits) {
    Search s;
    s.http->setAnswer([](const HttpRequest&) { return HttpResponse{.status = 503}; });
    s.run();
    s.source->cancel();
    s.run(Millis(60000));
    CHECK_EQ(s.asked(), 1u);
    CHECK_EQ(s.outcome->calls, 0);
}

// A server that says nothing: each request ends after idleTimeout, and there is time for another two.
TEST(silent) {
    Search s;
    std::string at;
    for (Millis now{0}, asked{0}; now < Millis(40000); now += Millis(500)) {
        if (s.asked() > static_cast<std::size_t>(std::ranges::count(at, ' '))) {
            asked = now;
            at += std::to_string(now.count()) + " ";
            CHECK_EQ(s.http->requests().back().idleTimeout.count(), 10000);
        }
        if (s.http->waiting() && now - asked >= s.http->requests().back().idleTimeout) {
            s.http->setAnswer([](const HttpRequest&) -> Result<HttpResponse> { return Error{ErrorKind::Timeout, 0, ""}; });
            s.run();
        }
        s.executor->advance(Millis(500));
    }
    CHECK_EQ(at, "0 12000 25000 ");
    CHECK(s.outcome->calls == 1 && s.outcome->error && s.outcome->error->code == ArtworkError::Timeout);
}

}  // namespace
