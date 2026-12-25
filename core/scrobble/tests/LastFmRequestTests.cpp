//
//  LastFmRequestTests.cpp
//  foo_jl_scrobble_mac
//
//  Signing, encoding and parameter assembly
//

#include "scrobble/LastFmRequest.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;
using LastFmRequest::Params;

static Track track() {
    return makeTrack("Cher & Co", "Believe", 222, WallTime(std::chrono::seconds(1751000000)));
}

// Base string: api_keyKEY123artistCher & Coget-token[0]v=1methodtrack.scrobbleskSESSIONtrackBelievemysecret
TEST(signature_golden) {
    Params params{{"method", "track.scrobble"}, {"api_key", "KEY123"}, {"sk", "SESSION"}, {"artist", "Cher & Co"},
                  {"track", "Believe"}, {"get-token[0]", "v=1"}, {"format", "json"}, {"callback", "cb"}};
    const std::string sig = LastFmRequest::signature(params, "mysecret");
    CHECK_EQ(sig, "1fb3586c1796e18e4d7ffb4dad934442");
    CHECK(sig != LastFmRequest::signature(params, "othersecret"));
    params.erase("format");
    params.erase("callback");
    CHECK_EQ(LastFmRequest::signature(params, "mysecret"), sig);
}

TEST(encode) {
    CHECK_EQ(LastFmRequest::encode("a&b=c+d#e"), "a%26b%3Dc%2Bd%23e");
    CHECK_EQ(LastFmRequest::encode("hello world"), "hello%20world");
    CHECK_EQ(LastFmRequest::encode("plain"), "plain");
}

TEST(form_body) {
    CHECK_EQ(LastFmRequest::formBody({{"track", "Back In Black"}, {"artist", "AC/DC"}}), "artist=AC/DC&track=Back%20In%20Black");
    CHECK_EQ(LastFmRequest::formBody({}), "");
}

// Optional fields only when set
TEST(now_playing) {
    Track t = track();
    t.album = "Believe";
    t.albumArtist = "";
    const Params p = LastFmRequest::nowPlaying(t, "SK");
    CHECK_EQ(p.at("method"), "track.updateNowPlaying");
    CHECK_EQ(p.at("sk"), "SK");
    CHECK_EQ(p.at("artist"), "Cher & Co");
    CHECK_EQ(p.at("track"), "Believe");
    CHECK_EQ(p.at("album"), "Believe");
    CHECK_EQ(p.at("duration"), "222");
    CHECK(!p.contains("trackNumber"));
    CHECK(!p.contains("timestamp"));
    CHECK(!p.contains("albumArtist"));
}

TEST(scrobble_batch) {
    Track b = makeTrack("B", "Two", 100, WallTime(std::chrono::seconds(1751000500)));
    b.albumArtist = "Various";
    const Params p = LastFmRequest::scrobble(std::vector<Track>{track(), b}, "SK");
    CHECK_EQ(p.at("method"), "track.scrobble");
    CHECK_EQ(p.at("artist[0]"), "Cher & Co");
    CHECK_EQ(p.at("timestamp[0]"), "1751000000");
    CHECK_EQ(p.at("artist[1]"), "B");
    CHECK_EQ(p.at("track[1]"), "Two");
    CHECK_EQ(p.at("timestamp[1]"), "1751000500");
    CHECK_EQ(p.at("albumArtist[1]"), "Various");
    CHECK(!p.contains("album[1]"));
    CHECK(!p.contains("artist[2]"));
}
