//
//  ScrobblerTests.cpp
//  foo_jl_scrobble_mac
//
//  What fixtures/scenarios.txt has no words for: open menus, the system's
//  error numbers, pages in other encodings
//

#include "FakeWorld.h"

#include <limits>

using namespace fake;

namespace {

struct Fixture {
    World w;
    std::unique_ptr<Scrobbler> s;

    std::size_t sent() const { return w.network->sent.size(); }
    void answer(std::size_t index, const std::string& body) { finish(index, FakeHttp::text(200, body)); }
    /// No reply. The number is one that Last.fm uses too.
    void fail(std::size_t index, int code) { finish(index, Error{ErrorKind::Unreachable, code, "no route"}); }
    void finish(std::size_t index, Result<HttpResponse> result) {
        CHECK(w.network->finish(index, std::move(result)));
        w.executor->runAll();
    }
    void play(const char* title) {
        s->submitter.submit(track({"Vela Norn", title, 200, 900}, w.clock->wall()));
        w.executor->runAll();
    }
};

/// With an account; what the start asks for are the requests 0 and 1
struct SignedIn : Fixture {
    SignedIn() {
        w.secrets->held = {{"lastfm_session", "k1"}, {"lastfm_username", "quietfox"}};
        s = w.scrobbler();
        s->submitter.start();
        w.executor->runAll();
        CHECK_EQ(sent(), std::size_t{2});
    }
};

/// The browser is open; the token was request 0
struct SigningIn : Fixture {
    SigningIn() {
        s = w.scrobbler();
        s->auth.start(nullptr);
        answer(0, R"({"token":"tok1"})");
        CHECK(s->auth.state() == AuthState::WaitingForApproval);
    }
};

struct Streak : Fixture {
    explicit Streak(std::int64_t interval) {
        s = w.scrobbler();
        s->settings.set(Settings::kStreakRequestInterval, interval);
        s->streaks.start("quietfox", nullptr, [](const StreakDiscovery::Outcome&) {});
        answer(0, "{}");
        answer(1, "{}");
        w.advance(0);
    }
};

} // namespace

TEST(the_client_it_wants) {
    const HttpClientOptions options = Scrobbler::httpOptions();
    CHECK(options.cookies && options.diskCache && options.userAgent.empty());
    CHECK_EQ(options.connectionsPerHost, 0);
}

TEST(no_retry_while_a_menu_is_open) {
    SignedIn f;
    f.play("One");
    f.answer(2, R"({"error":11,"message":"Service Offline"})");
    CHECK(f.s->submitter.state() == SubmitterState::Sleeping);
    f.w.executor->setTracking(true);
    f.w.advance(20);
    CHECK_EQ(f.sent(), std::size_t{3});
    f.w.executor->setTracking(false);
    f.w.advance(0);
    CHECK_EQ(f.sent(), std::size_t{4});
}

TEST(sign_in_waits_while_a_menu_is_open) {
    SigningIn f;
    f.w.executor->setTracking(true);
    f.w.advance(700);
    CHECK_EQ(f.sent(), std::size_t{1});
    CHECK(f.s->auth.state() == AuthState::WaitingForApproval);
    f.w.executor->setTracking(false);
    f.w.advance(0);
    CHECK_EQ(f.sent(), std::size_t{2});
    CHECK(f.s->auth.state() == AuthState::Error);   // the time was up long ago
}

TEST(numbers_of_the_system_are_not_last_fms) {
    // Last.fm's 11 is worth another try, its 9 ends the session, its 10 stops everything
    for (const int code : {9, 10, 11}) {
        SignedIn f;
        std::size_t dropped = 0;
        const auto token = f.s->submitter.dropped.add([&](const ApiError&, std::size_t n) { dropped += n; });
        f.play("One");
        f.fail(2, code);
        CHECK_EQ(dropped, std::size_t{1});
        CHECK(f.s->submitter.state() == SubmitterState::Idle);
        CHECK(f.s->auth.isAuthenticated());
        CHECK_EQ(f.s->queue.pendingCount(), 0);

        f.s->submitter.sendNowPlaying(track({"Vela Norn", "Two", 200, 0}, f.w.clock->wall()));
        f.fail(3, code);
        CHECK(f.s->auth.isAuthenticated());
    }
    // 14: not approved yet
    SigningIn f;
    f.w.advance(3);
    f.fail(1, 14);
    CHECK(f.s->auth.state() == AuthState::Error);
}

TEST(signing_out_takes_the_picture_away) {
    SignedIn f;
    f.answer(1, R"({"user":{"name":"quietfox","image":[{"size":"large","#text":"https://img.example/l.png"}]}})");
    f.answer(0, R"({"user":{"name":"quietfox","image":[{"size":"large","#text":"https://img.example/l.png"}]}})");
    CHECK_EQ(f.sent(), std::size_t{3});
    f.answer(2, "GIF89a");
    CHECK(f.s->auth.picture() != nullptr);
    CHECK_EQ(f.s->auth.pictureUrl(), "https://img.example/l.png");
    f.s->auth.signOut();
    CHECK(f.s->auth.picture() == nullptr);
    CHECK_EQ(f.s->auth.pictureUrl(), "");
}

TEST(stored_streak_intervals_out_of_range) {
    Streak longest(std::numeric_limits<std::int64_t>::max());
    longest.w.advance(100);
    CHECK_EQ(longest.sent(), std::size_t{2});
    // In milliseconds it would be positive
    Streak negative(-9'223'372'036'854'776);
    CHECK_EQ(negative.sent(), std::size_t{3});
}

TEST(no_progress_after_a_streak_is_cancelled) {
    Fixture f;
    f.s = f.w.scrobbler();
    int told = 0, ended = 0;
    const auto id = f.s->streaks.start("quietfox", [&](std::int64_t, bool, std::int64_t) { ++told; }, [&](const StreakDiscovery::Outcome&) { ++ended; });
    const std::string plays = R"({"recenttracks":{"track":[{"name":"One","artist":{"#text":"Vela Norn"},"date":{"uts":"1803900000"}}]}})";
    f.answer(0, plays);
    f.answer(1, plays);
    f.w.advance(5);
    CHECK_EQ(told, 1);
    // The answer posts the progress behind the cancelling
    CHECK(f.w.network->finish(2, FakeHttp::text(200, plays)));
    f.w.executor->postMain([&] { f.s->streaks.cancel(id); });
    f.w.executor->runAll();
    CHECK_EQ(told, 1);
    CHECK_EQ(ended, 1);
}

TEST(artist_pages_that_are_not_utf_8) {
    const auto imageIn = [](const std::string& page) {
        Fixture f;
        f.s = f.w.scrobbler();
        std::string found = "not told";
        f.s->artistImages.find("Vela Norn", [&](const ApiReply<ArtistImages::Image>& reply) { found = reply.value.value_or("none"); });
        f.answer(0, page);
        return found;
    };
    const std::string image = R"(<meta property="og:image" content="https://img.example/1.jpg">)";
    CHECK_EQ(imageIn(image), "https://img.example/1.jpg");
    CHECK_EQ(imageIn(image + "\xA9 2001"), "https://img.example/1.jpg");
    CHECK_EQ(imageIn(image + "Caf\xE9 x"), "none");
}
