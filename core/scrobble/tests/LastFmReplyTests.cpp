//
//  LastFmReplyTests.cpp
//  foo_jl_scrobble_mac
//
//  Parsing of Last.fm's replies, endpoint by endpoint
//

#include "scrobble/LastFmReply.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;
using LastFmReply::Reply;

static Json json(std::string_view text) {
    const Reply r = LastFmReply::decode(text);
    CHECK(r.kind == Reply::Kind::Answer);
    return r.json;
}

TEST(decode) {
    Reply r = LastFmReply::decode(R"({"error":9,"message":"Invalid session key"})");
    CHECK(r.kind == Reply::Kind::ApiError);
    CHECK_EQ(r.errorCode, 9);
    CHECK_EQ(r.message, "Invalid session key");
    r = LastFmReply::decode(R"({"error":"29"})");
    CHECK_EQ(r.errorCode, 29);
    CHECK_EQ(r.message, "Unknown error");
    // Present is enough, whatever it holds
    r = LastFmReply::decode(R"({"error":null,"message":null,"token":"t"})");
    CHECK(r.kind == Reply::Kind::ApiError);
    CHECK_EQ(r.errorCode, 8);
    CHECK_EQ(r.message, "Unknown error");

    CHECK(LastFmReply::decode("").kind == Reply::Kind::NotJson);
    CHECK(LastFmReply::decode("<html></html>").kind == Reply::Kind::NotJson);
    CHECK(LastFmReply::decode("[]").kind == Reply::Kind::NotAnObject);
}

TEST(scrobble_counts) {
    const auto counts = [](const char* reply) {
        const auto c = LastFmReply::scrobbleCounts(json(reply));
        return c ? std::to_string(c->accepted) + "/" + std::to_string(c->ignored) : "none";
    };
    CHECK_EQ(counts(R"({"scrobbles":{"@attr":{"accepted":"48","ignored":"2"}}})"), "48/2");
    CHECK_EQ(counts(R"({"scrobbles":{"@attr":{"accepted":"1","ignored":null}}})"), "1/0");
    // Without them nothing says that the plays have arrived
    for (const char* reply : {"{}", R"({"scrobbles":"nope"})", R"({"scrobbles":{"@attr":{"accepted":null}}})", R"({"scrobbles":{"@attr":{"accepted":{}}}})",
                              R"({"scrobbles":{"@attr":{"accepted":[]}}})"})
        CHECK_EQ(counts(reply), "none");
}

TEST(api_errors) {
    const auto shown = [](const char* body) {
        const Reply r = LastFmReply::decode(body);
        return r.kind == Reply::Kind::ApiError ? std::to_string(r.errorCode) + " " + r.message : "none";
    };
    CHECK_EQ(shown(R"({"token":"x"})"), "none");
    CHECK_EQ(shown(R"({"error":9,"message":"Invalid session"})"), "9 Invalid session");
    CHECK_EQ(shown(R"({"error":{"code":"16","#text":"Try again"}})"), "16 Try again");      // GNU FM
    CHECK_EQ(shown(R"({"error":[]})"), "8 Unknown error");                                  // one that is tried again
}

TEST(token_and_now_playing) {
    CHECK_EQ(LastFmReply::token(json(R"({"token":"abc"})")).value_or("none"), "abc");
    CHECK(!LastFmReply::token(json(R"({"token":""})")));
    CHECK(!LastFmReply::token(json("{}")));
    CHECK(LastFmReply::confirmsNowPlaying(json(R"({"nowplaying":{}})")));
    CHECK(!LastFmReply::confirmsNowPlaying(json("{}")));
}

TEST(session) {
    const auto s = LastFmReply::session(json(R"({"session":{"name":"quietfox","key":"k3y","subscriber":1}})"));
    CHECK(s && s->isValid() && s->isSubscriber);
    CHECK_EQ(s ? s->key : "", "k3y");
    CHECK_EQ(s ? s->username : "", "quietfox");
    CHECK(!LastFmReply::session(json(R"({"session":{"name":"quietfox","key":""}})")));
    CHECK(!LastFmReply::session(json(R"({"session":{"key":"k3y"}})")));
    CHECK(!LastFmReply::session(json("{}")));
    CHECK(!Session().isValid());
}

TEST(user_info) {
    const Json both = json(R"({"user":{"name":"quietfox","image":[{"size":"large","#text":"https://img/l.png"},
        {"size":"extralarge","#text":"https://img/xl.png"}]}})");
    CHECK_EQ(LastFmReply::username(both).value_or("none"), "quietfox");
    CHECK_EQ(LastFmReply::userImageUrl(both), "https://img/xl.png");
    CHECK_EQ(LastFmReply::userImageUrl(json(R"({"user":{"image":[{"size":"large","#text":"https://img/l.png"}]}})")),
             "https://img/l.png");
    CHECK(!LastFmReply::username(json("{}")));
    CHECK_EQ(LastFmReply::userImageUrl(json("{}")), "");
}

TEST(recent_tracks) {
    const Json multi = json(R"({"recenttracks":{"track":[{"name":"One"},{"name":"Two"}],"@attr":{"totalPages":"7","total":"1234"}}})");
    CHECK_EQ(LastFmReply::recentTracks(multi).size(), 2);
    CHECK_EQ(LastFmReply::totalPages(multi), 7);
    CHECK_EQ(LastFmReply::totalTracks(multi), 1234);

    const Json::Array single = LastFmReply::recentTracks(json(R"({"recenttracks":{"track":{"name":"Solo"}}})"));
    CHECK_EQ(single.size(), 1);
    CHECK_EQ(single.empty() ? "" : single[0].stringOr("name"), "Solo");

    CHECK_EQ(LastFmReply::recentTracks(json("{}")).size(), 0);
    CHECK_EQ(LastFmReply::totalPages(json("{}")), 0);
    CHECK_EQ(LastFmReply::totalTracks(json("{}")), 0);
}

TEST(actual_scrobbles) {
    const auto actual = [](std::string_view tracks) {
        const Json reply = json(R"({"recenttracks":{"track":)" + std::string(tracks) + "}}");
        return LastFmReply::containsActualScrobbles(LastFmReply::recentTracks(reply));
    };
    CHECK(!actual(R"([{"name":"X","@attr":{"nowplaying":"true"}}])"));
    CHECK(actual(R"([{"name":"X","@attr":{"nowplaying":"true"}},{"name":"Y","date":{"uts":"1751000000"}}])"));
    CHECK(!actual("[]"));
    CHECK(!actual(R"(["X",null,7])"));
    // Without recentTracks(), which already leaves out what isn't an object
    const Json::Array odd{Json::string("X"), Json(), Json::integer(7)};
    CHECK(!LastFmReply::containsActualScrobbles(odd));
}

TEST(top_items) {
    const Json reply = json(R"({"topartists":{"artist":[{"name":"Radiohead","playcount":"99"}]}})");
    const std::vector<ChartItem> artists = LastFmReply::topItems(reply, "topartists", "artist", true);
    CHECK_EQ(artists.size(), 1);
    CHECK_EQ(artists.empty() ? "" : artists[0].artist, "Radiohead");
    CHECK_EQ(LastFmReply::topItems(reply, "topartists", "artist", false).at(0).artist, "");
    CHECK_EQ(LastFmReply::topItems(reply, "topalbums", "album", false).size(), 0);
    // Unlike a recent track, a single item isn't taken without its list
    CHECK_EQ(LastFmReply::topItems(json(R"({"topalbums":{"album":{"name":"A"}}})"), "topalbums", "album", false).size(), 0);
}

TEST(album_and_track_info) {
    CHECK_EQ(LastFmReply::albumImageUrl(json(R"({"album":{"image":[{"size":"large","#text":"https://img/cover.png"}]}})")),
             "https://img/cover.png");
    LastFmReply::TrackInfo info = LastFmReply::trackInfo(json(
        R"({"track":{"album":{"title":"OK Computer","image":[{"size":"medium","#text":"https://img/m.png"}]}}})"));
    CHECK_EQ(info.albumName.value_or("none"), "OK Computer");
    CHECK_EQ(info.imageUrl, "https://img/m.png");
    info = LastFmReply::trackInfo(json("{}"));
    CHECK(!info.albumName);
    CHECK_EQ(info.imageUrl, "");
}
