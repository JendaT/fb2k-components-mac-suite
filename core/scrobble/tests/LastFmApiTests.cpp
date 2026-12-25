//
//  LastFmApiTests.cpp
//  foo_jl_scrobble_mac
//
//  What fixtures/scenarios.txt doesn't cover
//

#include "FakeWorld.h"

#include "scrobble/LastFmConstants.h"

using namespace fake;

TEST(errors_of_the_network) {
    const std::string address = "https://ws.audioscrobbler.com/2.0/?api_key=testkey&format=json";
    const ApiError offline = networkError({ErrorKind::Unreachable, -1009, address + ": The Internet connection appears to be offline."});
    CHECK_EQ(offline.message, "The Internet connection appears to be offline.");
    CHECK_EQ(offline.code, -1009);
    CHECK(offline.source == ApiError::Source::Network);
    CHECK_EQ(networkError({ErrorKind::Timeout, 0, address}).message, "The request timed out.");
    CHECK_EQ(networkError({ErrorKind::Failed, 302, address + ": too many redirects"}).message, "too many redirects");
    // The address is never shown: the key is in it
    for (const Error& e : {Error{ErrorKind::TooLarge, 0, address}, Error{ErrorKind::Cancelled, 0, address}, Error{}, Error{ErrorKind::Failed, 1, address + ": "}})
        CHECK_EQ(networkError(e).message, "The request failed.");
    // A number of the system's that Last.fm has too means nothing
    CHECK(!requiresReauth({ApiError::Source::Network, 9, ""}));
    CHECK(requiresReauth(lastFmError(LastFmErrorInvalidSessionKey, "")));
}

TEST(timeouts) {
    World w;
    const auto s = w.scrobbler();
    s->api.fetchRecentCount("quietfox", 0, [](const auto&) {});
    s->artistImages.find("Ada Rook", [](const auto&) {});
    CHECK_EQ(w.network->sent.at(0).request.idleTimeout.count(), 30000);
    CHECK_EQ(w.network->sent.at(0).request.totalTimeout.count(), 60000);
    CHECK_EQ(w.network->sent.at(1).request.idleTimeout.count(), 10000);
    CHECK_EQ(w.network->sent.at(1).request.totalTimeout.count(), 60000);
}

TEST(redirects_and_timeouts_of_each_kind_of_server) {
    World w;
    const auto s = w.scrobbler();
    const auto follows = [&](const HttpRequest& r) {
        Redirect next{"https://elsewhere.example/", r.headers};
        if (r.onRedirect) r.onRedirect(next);
        return next.follow;
    };
    s->api.requestToken([](const auto&) {});
    CHECK(follows(w.network->sent.back().request));
    // Neither a token nor another server's session key may go on to a different address
    const std::size_t first = w.network->sent.size();
    named(*s, "customgnufm").connect("https://fm.example", "", "", [](const auto&) {});
    named(*s, "listenbrainz").connect("", "", "token", [](const auto&) {});
    named(*s, "pleroma").connect("https://social.example", "", "token", [](const auto&) {});
    s->serviceHttp.send("https://x.example/", "Bearer token", Json::object(), [](const auto&) {});
    CHECK_EQ(w.network->sent.size(), first + 4);
    for (std::size_t i = first; i < w.network->sent.size(); ++i) {
        const HttpRequest& r = w.network->sent[i].request;
        test::report(!follows(r), __FILE__, __LINE__, r.url);
        CHECK_EQ(r.idleTimeout.count(), 30000);
        CHECK_EQ(r.totalTimeout.count(), 60000);
    }
}

// A play that may have arrived isn't sent again to a server that can't recognise it
TEST(connections_that_broke) {
    struct Case { Error error; bool mayHaveArrived; };
    for (const Case& c : {Case{{ErrorKind::Timeout, 0, "a"}, true},
                          Case{{ErrorKind::Unreachable, -1005, "a: The network connection was lost."}, true},
                          Case{{ErrorKind::Unreachable, 12030, "a: WinHTTP error 12030"}, true},
                          Case{{ErrorKind::Unreachable, 12152, "a: WinHTTP error 12152"}, true},
                          Case{{ErrorKind::Unreachable, 0, "a: the connection broke"}, true},
                          Case{{ErrorKind::Unreachable, -1009, "a: offline"}, false},
                          Case{{ErrorKind::Unreachable, -1004, "a: refused"}, false},
                          Case{{ErrorKind::Unreachable, 12007, "a: no such name"}, false},
                          Case{{ErrorKind::Unreachable, 12029, "a: refused"}, false},
                          Case{{ErrorKind::Failed, 0, "a"}, false},
                          Case{{ErrorKind::Malformed, 0, "a"}, false}})
        test::report(mayHaveArrived(c.error) == c.mayHaveArrived, __FILE__, __LINE__, std::to_string(c.error.code) + " " + c.error.message);
}

// As in the releases: "+" is not escaped in a GET, and Last.fm reads it as a space
TEST(plus_in_a_name) {
    World w;
    const auto s = w.scrobbler();
    s->api.fetchTrackInfo("A+B", "C&D=E", [](const auto&) {});
    CHECK_EQ(w.network->sent.at(0).request.url,
             "https://ws.audioscrobbler.com/2.0/?api_key=testkey&artist=A+B&format=json&method=track.getInfo&track=C%26D%3DE");
}

TEST(replies_come_on_the_main_thread_and_not_to_the_dead) {
    World w;
    auto s = w.scrobbler();
    int replies = 0;
    s->api.fetchRecentCount("quietfox", 0, [&](const auto&) { ++replies; });
    w.network->finish(0, FakeHttp::text(500, "{}"));    // the status doesn't matter
    CHECK_EQ(replies, 0);
    w.executor->runMain();
    CHECK_EQ(replies, 1);
    s->api.fetchRecentCount("quietfox", 0, [&](const auto&) { ++replies; });
    s.reset();
    w.network->finish(1, FakeHttp::text(200, "{}"));
    w.executor->runMain();
    CHECK_EQ(replies, 1);
}

TEST(no_more_than_a_batch) {
    World w;
    const auto s = w.scrobbler();
    s->api.setSession(Session{"k1", "quietfox", false});
    std::vector<Track> tracks;
    for (const scenarios::Play& p : scenarios::numbered(60)) tracks.push_back(track(p, w.clock->wall()));
    s->api.scrobble(tracks, [](const auto&) {});
    const HttpRequest& r = w.network->sent.at(0).request;
    CHECK_EQ(scenarios::shortRequest(r.method, r.url, std::string(r.body.begin(), r.body.end())), "sent 50 scrobbles");
    // None: an answer without a request
    bool answered = false;
    s->api.scrobble({}, [&](const auto& reply) { answered = !reply.error; });
    CHECK(answered);
    CHECK_EQ(w.network->sent.size(), 1);
}
