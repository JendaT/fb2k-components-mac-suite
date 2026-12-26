//
//  ServiceProtocolTests.cpp
//  foo_jl_scrobble_mac
//
//  ListenBrainz and teal.fm requests, and what their replies mean
//

#include "FakeWorld.h"

#include "scrobble/AtProtoProtocol.h"
#include "scrobble/ListenBrainzProtocol.h"

using namespace fake;
using Outcome = SubmitResult::Outcome;
using ListenBrainz::TokenCheck;

namespace {

const ClientInfo kClient{"9", "foobar2000 for Mac", "macOS"};
const std::string kDid = "did:plc:abcdefghijklmnopqrstuvwx";

Track play(const std::string& title) {
    Track t = makeTrack("Bj\u00F6rk & Co", title, 200, fromUnixSeconds(1750000000));
    t.album.reset();
    return t;
}
ServiceReply reply(int status, std::string body, Headers headers = {}) { return {status, std::move(headers), std::move(body), {}, false}; }
SubmitResult lb(int status, std::string body, std::size_t count = 1, Headers headers = {}) {
    return ListenBrainz::resultFor(reply(status, std::move(body), std::move(headers)), count);
}
Json json(const std::string& text) { return text.empty() ? Json() : parseJson(text).value(); }
SubmitResult teal(int status, const std::string& body, const Headers& headers = {}) {
    return AtProto::resultFor(status, json(body), headers, fromUnixSeconds(1000));
}

} // namespace

TEST(listens) {
    Track t = play("Song");
    const std::string info = R"x("additional_info":{"duration":200,"media_player":"foobar2000","submission_client":"foo_jl_scrobble (foobar2000 for Mac)","submission_client_version":"9")x";
    const std::string names = "\"artist_name\":\"Bj\u00F6rk & Co\"";
    // No empty release name, and one duration only
    CHECK_EQ(scenarios::sortedJson(ListenBrainz::submission(std::vector{t}, kClient)),
             R"({"listen_type":"single","payload":[{"listened_at":1750000000,"track_metadata":{)" + info + "}," + names + R"(,"track_name":"Song"}}]})");
    t.album = "";
    CHECK(scenarios::sortedJson(ListenBrainz::nowPlaying(t, kClient)).find("release_name") == std::string::npos);
    t.album = "Album";
    t.trackNumber = 3;
    CHECK_EQ(scenarios::sortedJson(ListenBrainz::nowPlaying(t, kClient)),
             R"({"listen_type":"playing_now","payload":[{"track_metadata":{)" + info + R"(,"tracknumber":"3"},)" + names + R"(,"release_name":"Album","track_name":"Song"}}]})");
    const Json many = ListenBrainz::submission(std::vector{t, t}, kClient);
    CHECK_EQ(many.stringOr("listen_type"), "import");
    CHECK_EQ(many.find("payload")->asArray()->size(), 2);
    // More than 24 days would be refused
    t.duration = 24 * 24 * 3600 + 1;
    CHECK(scenarios::sortedJson(ListenBrainz::nowPlaying(t, kClient)).find("duration") == std::string::npos);
}

TEST(listenbrainz_replies) {
    const SubmitResult ok = lb(200, R"({"status":"ok"})", 7);
    CHECK(ok.outcome == Outcome::Accepted);
    CHECK_EQ(ok.accepted, 7);
    // A status of 200 alone is no success
    for (const char* body : {"<!DOCTYPE html><title>Verifying your browser</title>", "", R"({"code":200,"error":"Invalid Method"})"})
        CHECK(lb(200, body).outcome == Outcome::Retry);
    const SubmitResult bad = lb(401, R"({"code":401,"error":"Invalid authorization token."})");
    CHECK(bad.outcome == Outcome::NeedsSignIn);
    CHECK_EQ(bad.error->message, "Invalid authorization token.");
    CHECK(lb(401, "Invalid token: Invalid token").outcome == Outcome::NeedsSignIn);
    CHECK(lb(400, "{}", 5).outcome == Outcome::Split);
    CHECK(lb(400, "{}").outcome == Outcome::Drop);
    CHECK(lb(413, "", 5).outcome == Outcome::Split);
    CHECK(lb(409, "{}", 5).outcome == Outcome::Split);
    CHECK(lb(409, "{}").outcome == Outcome::Accepted);          // already there
    CHECK_EQ(lb(409, "{}").ignored, 1);
    CHECK(lb(404, "").outcome == Outcome::Pause);
    CHECK(lb(502, "").outcome == Outcome::Retry);
    CHECK(lb(400, "\n<html>Bad Request</html>").outcome == Outcome::Pause);     // a proxy's page doesn't drop plays
    const SubmitResult slow = lb(429, "{}", 1, {{"x-ratelimit-reset-in", "12"}});
    CHECK(slow.outcome == Outcome::Retry);
    CHECK_EQ(slow.retryAfter, 12.0);
    CHECK_EQ(lb(429, "{}", 1, {{"Retry-After", "90000"}}).retryAfter, 3600.0);
}

TEST(rejected_token) {
    const SubmitResult r = lb(401, R"({"error":"Account paused"})");
    CHECK(ListenBrainz::resultForRejection(r, TokenCheck::Invalid).outcome == Outcome::NeedsSignIn);
    CHECK(ListenBrainz::resultForRejection(r, TokenCheck::Unknown).outcome == Outcome::Retry);      // an outage: keep the token
    const SubmitResult paused = ListenBrainz::resultForRejection(r, TokenCheck::Valid);
    CHECK(paused.outcome == Outcome::Pause);
    CHECK_EQ(paused.error->message, "Account paused");
    CHECK(ListenBrainz::checkRejectedFor(TokenCheck::Invalid, 0) == TokenCheck::Unknown);
    CHECK(ListenBrainz::checkRejectedFor(TokenCheck::Invalid, 299) == TokenCheck::Unknown);
    CHECK(ListenBrainz::checkRejectedFor(TokenCheck::Invalid, 300) == TokenCheck::Invalid);
    CHECK(ListenBrainz::checkRejectedFor(TokenCheck::Valid, 0) == TokenCheck::Valid);
}

TEST(token_checks) {
    const auto check = [](int status, const char* body) { return ListenBrainz::tokenReplyFor(reply(status, body)); };
    const auto valid = check(200, R"({"code":200,"valid":true,"user_name":"ann"})");
    CHECK(valid.check == TokenCheck::Valid);
    CHECK(valid.username == "ann");
    const auto invalid = check(200, R"({"code":200,"valid":false})");
    CHECK(invalid.check == TokenCheck::Invalid);
    CHECK(!invalid.username);
    CHECK(check(401, "").check == TokenCheck::Invalid);
    CHECK(check(200, "<html>").check == TokenCheck::Unknown);
    CHECK(check(503, "").check == TokenCheck::Unknown);
}

TEST(addresses) {
    const std::string lbz = "/apis/listenbrainz";
    const auto shown = [](const char* typed, const std::string& suffix) { return normalizedServer(typed, suffix).value_or("none"); };
    CHECK_EQ(shown(" https://m.example.org/ ", lbz), "https://m.example.org/apis/listenbrainz");
    CHECK_EQ(shown("https://m.example.org/apis/listenbrainz/1/", lbz), "https://m.example.org/apis/listenbrainz");
    CHECK_EQ(shown("HTTP://nas:42010", lbz), "http://nas:42010/apis/listenbrainz");
    CHECK_EQ(shown("https://x.org/lb/1", ""), "https://x.org/lb");
    // As NSURLComponents wrote them: the address is stored, and compared to tell whose queue it is
    CHECK_EQ(shown("https://X.org:/a b//", ""), "https://X.org/a%20b");
    CHECK_EQ(shown("https://\u017Elu.cz/\u017E?a=1#f", ""), "https://xn--lu-1va.cz/%C5%BE");
    CHECK_EQ(shown("https://%C5%BElu.cz", ""), "https://xn--lu-1va.cz");
    CHECK_EQ(shown("https://x.org/%FF", ""), "https://x.org");
    for (const char* typed : {"m.example.org", "ftp://x.org", "https://a:b@x.org", "https://@x.org", "https://x%20y", "https://a%2Fb", ""}) CHECK_EQ(shown(typed, ""), "none");
}

TEST(unencrypted_addresses) {
    for (const char* s : {"https://x.org", "http://localhost:1", "http://127.0.0.1", "http://192.168.1.5:42010", "http://10.0.0.2", "http://172.20.0.1",
                          "http://[::1]:80", "http://[fd00::1]", "http://nas", "http://nas.local"})
        test::report(!isServerInsecure(s), __FILE__, __LINE__, s);
    for (const char* s : {"http://x.org", "http://8.8.8.8", "http://172.32.0.1", "http://10.evil.com", "http://10.0.0.evil", "http://100.100.1.1", "http://[2001:db8::1]"})
        test::report(isServerInsecure(s), __FILE__, __LINE__, s);
}

TEST(teal_records) {
    Track t = play("Song");
    CHECK_EQ(scenarios::sortedJson(AtProto::playRecord(t, kClient).value()),
             "{\"$type\":\"fm.teal.feed.play\",\"artists\":[{\"artistName\":\"Bj\u00F6rk & Co\"}],\"duration\":200,\"playedTime\":\"2025-06-15T15:06:40Z\","
             "\"submissionClientAgent\":\"foo_jl_scrobble\\/9 (macOS)\",\"trackName\":\"Song\"}");
    const std::string longName(257, 'x');
    CHECK(!AtProto::playRecord(play(longName), kClient));
    t.album = longName;                                         // left out
    CHECK(!AtProto::playRecord(t, kClient)->find("releaseName"));
    t.album = "Album";
    CHECK_EQ(AtProto::playRecord(t, kClient)->stringOr("releaseName"), "Album");
}

TEST(teal_record_keys) {
    const std::string key = AtProto::recordKey(play("Song"));
    CHECK_EQ(key.size(), 13);
    CHECK(std::string_view("234567abcdefghij").find(key[0]) != std::string_view::npos);
    CHECK_EQ(key.find_first_not_of("234567abcdefghijklmnopqrstuvwxyz"), std::string::npos);
    // The same play addresses the same record, and keys sort by time
    CHECK_EQ(key, AtProto::recordKey(play("Song")));
    CHECK(key != AtProto::recordKey(play("Other")));
    Track later = play("Song");
    later.timestamp += 1;
    CHECK(key < AtProto::recordKey(later));
}

TEST(teal_identity) {
    const Json document = json(R"({"id":")" + kDid + R"(","alsoKnownAs":["at://ann.bsky.social"],"service":[{"id":"#atproto_pds",)"
                               R"("type":"AtprotoPersonalDataServer","serviceEndpoint":"https://pds.example"}]})");
    CHECK(AtProto::serverFromIdentity(document, kDid, "Ann.bsky.social") == "https://pds.example");
    CHECK(!AtProto::serverFromIdentity(document, kDid, "eve.bsky.social"));
    CHECK(!AtProto::serverFromIdentity(document, "did:plc:other", "ann.bsky.social"));
    CHECK(AtProto::identityUrl(kDid) == "https://plc.directory/" + kDid);
    CHECK(AtProto::identityUrl("did:web:x.org") == "https://x.org/.well-known/did.json");
    for (const char* did : {"did:web:x.org/evil", "did:plc:short", "did:key:x", "did:web:", ""}) CHECK(!AtProto::identityUrl(did));
}

TEST(teal_replies) {
    CHECK(teal(200, R"({"uri":"at://x"})").outcome == Outcome::Accepted);
    CHECK(teal(200, "").outcome == Outcome::Retry);
    CHECK(teal(401, "").outcome == Outcome::NeedsSignIn);
    CHECK(teal(400, R"({"error":"InvalidRequest"})").outcome == Outcome::Drop);
    CHECK(teal(400, "").outcome == Outcome::Pause);             // from a proxy
    CHECK(teal(503, "").outcome == Outcome::Retry);
    CHECK_EQ(teal(429, "{}", {{"ratelimit-reset", "1090"}}).retryAfter, 90.0);
    CHECK_EQ(teal(429, "{}", {{"RateLimit-Reset", "900"}}).retryAfter, 0.0);
    CHECK(AtProto::needsNewSession(400, json(R"({"error":"ExpiredToken"})")));
    CHECK(AtProto::needsNewSession(400, json(R"({"error":"InvalidToken"})")));
    CHECK(!AtProto::needsNewSession(400, json(R"({"error":"InvalidRequest"})")));
}
