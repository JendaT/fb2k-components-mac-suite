#include "cloud_streamer/MixcloudParser.h"
#include "common/Url.h"
#include <stdexcept>
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

static bool contains(const std::string& haystack, const std::string& needle) {
    return haystack.find(needle) != std::string::npos;
}

static std::string decodedOnce(const std::string& encoded) { return jl::url::decode(encoded).value_or(""); }

template <class F> static bool raises(F body) {
    try { body(); } catch (const std::invalid_argument&) { return true; }
    return false;
}

// Search response: valid payload
TEST(searchFull) {
    const char* json = R"({
        "data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": [
            {"node": {
                "name": "Deep Mix",
                "slug": "deep-mix",
                "audioLength": 3600,
                "owner": {"username": "dj1", "displayName": "DJ One"},
                "picture": {"url": "https://img.example/p.jpg"}
            }},
            {"node": {
                "name": "No Owner", "slug": "no-owner"
            }}
        ]}}}}}
    })";
    auto tracks = MixcloudParser::parseSearchResponse(json);
    CHECK(tracks.has_value());
    CHECK(tracks->size() == 1);  // node without username dropped
    const auto& t = tracks->at(0);
    CHECK_EQ(t.name, "Deep Mix");
    CHECK_EQ(t.slug, "deep-mix");
    CHECK_EQ(t.username, "dj1");
    CHECK_EQ(t.displayName, "DJ One");
    CHECK_EQ(t.thumbnailURL, "https://img.example/p.jpg");
    CHECK(t.duration == 3600.0);
    CHECK_EQ(t.webURL(), "https://www.mixcloud.com/dj1/deep-mix/");
    CHECK_EQ(t.internalURL(), "mixcloud://dj1/deep-mix");
}

// Search response: failure modes
TEST(searchFailures) {
    CHECK(!MixcloudParser::parseSearchResponse(std::nullopt).has_value());  // no data -> nullopt
    CHECK(!MixcloudParser::parseSearchResponse("not json").has_value());
    CHECK(!MixcloudParser::parseSearchResponse(
              R"({"errors": [{"message": "boom"}]})").has_value());  // GraphQL errors -> nullopt
    CHECK(!MixcloudParser::parseSearchResponse(R"({"data": {}})").has_value());  // missing viewer -> nullopt

    auto empty = MixcloudParser::parseSearchResponse(
        R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": []}}}}}})");
    CHECK(empty.has_value() && empty->empty());  // empty edges -> empty vector, not error
}

// Tracklist response: valid payload, non-track sections skipped
TEST(tracklistFull) {
    const char* json = R"({
        "data": {"cloudcastLookup": {
            "name": "Friday Mix",
            "owner": {"displayName": "DJ One"},
            "sections": [
                {"startSeconds": 0, "songName": "Opener", "artistName": "Artist A"},
                {},
                {"startSeconds": 300, "songName": "Second"},
                {"songName": ""}
            ]
        }}
    })";
    auto result = MixcloudParser::parseTracklistResponse(json);
    CHECK(result.success);
    CHECK_EQ(result.cloudcastName, "Friday Mix");
    CHECK_EQ(result.uploaderName, "DJ One");
    CHECK(result.sections.size() == 2);  // sections without songName skipped
    CHECK_EQ(result.sections[0].songName, "Opener");
    CHECK_EQ(result.sections[0].artistName, "Artist A");
    CHECK(result.sections[1].startSeconds == 300.0);
    CHECK(result.sections[1].artistName.empty());  // missing artist -> empty
}

// Tracklist response: failure modes
TEST(tracklistFailures) {
    auto r1 = MixcloudParser::parseTracklistResponse(std::nullopt);
    CHECK(!r1.success);
    CHECK_EQ(r1.errorMessage, "Empty response");

    auto r2 = MixcloudParser::parseTracklistResponse("not json");
    CHECK(!r2.success);
    CHECK_EQ(r2.errorMessage, "Failed to parse JSON response");

    auto r3 = MixcloudParser::parseTracklistResponse(R"({"errors": []})");
    CHECK(!r3.success);
    CHECK_EQ(r3.errorMessage, "GraphQL error");

    auto r4 = MixcloudParser::parseTracklistResponse(R"({"data": {"cloudcastLookup": null}})");
    CHECK(!r4.success);
    CHECK_EQ(r4.errorMessage, "Cloudcast not found");
}

// Tracklist with no sections still succeeds (mix without tracklist)
TEST(tracklistEmpty) {
    auto result = MixcloudParser::parseTracklistResponse(
        R"({"data": {"cloudcastLookup": {"name": "Mix", "sections": []}}})");
    CHECK(result.success);  // empty tracklist is not an error
    CHECK(result.sections.empty());
}

// Query builders
TEST(buildQueries) {
    std::string q = MixcloudParser::buildSearchQuery("techno", 10);
    CHECK(contains(q, "techno"));
    CHECK(contains(decodedOnce(q), "first:10"));
    CHECK(contains(q, "%22"));
    CHECK(!contains(q, "\""));  // no raw quotes in encoded query

    std::string body = MixcloudParser::buildTracklistQuery("dj1", "deep-mix");
    CHECK(contains(body, R"(username:\"dj1\")"));
    CHECK(contains(body, R"(slug:\"deep-mix\")"));
    CHECK(contains(body, "TrackSection"));
    CHECK(body.front() == '{' && body.back() == '}');
}

// Search text: escaped for GraphQL, then percent-encoded exactly once
TEST(searchText) {
    struct { const char* term; const char* inQuery; } cases[] = {
        {"deep house", "deep house"},
        {"above & beyond", "above & beyond"},
        {"a+b #1 50%", "a+b #1 50%"},
        {"say \"hi\"", "say \\\"hi\\\""},
        {"a\\b", "a\\\\b"},
        {"Bj\xc3\xb6rk", "Bj\xc3\xb6rk"},
    };
    for (const auto& c : cases) {
        std::string q = MixcloudParser::buildSearchQuery(c.term, 50);
        CHECK_EQ(decodedOnce(q),
                 std::string("{viewer{search{searchQuery(term:\"") + c.inQuery +
                     "\"){cloudcasts(first:50){edges{node{name slug audioLength "
                     "owner{username displayName} picture(width:200,height:200){url}}}}}}}}");  // decoding once gives the GraphQL text
        CHECK(q.find_first_of("&+# \"\\") == std::string::npos);  // no raw reserved characters
    }
    CHECK(MixcloudParser::buildSearchQuery("bad \xff", 50).empty());  // not UTF-8 -> empty
}

// A number that is missing or no number is 0
TEST(missingNumbers) {
    auto tracks = MixcloudParser::parseSearchResponse(R"({"data": {"viewer": {"search": {"searchQuery":
        {"cloudcasts": {"edges": [
            {"node": {"name": "A", "slug": "a", "owner": {"username": "u"}}},
            {"node": {"name": "B", "slug": "b", "owner": {"username": "u"}, "audioLength": "60"}}
        ]}}}}}})");
    CHECK(tracks.has_value() && tracks->size() == 2);
    for (const auto& track : *tracks) CHECK(track.duration == 0.0);
    auto list = MixcloudParser::parseTracklistResponse(R"({"data": {"cloudcastLookup": {"sections": [
        {"songName": "A"}, {"songName": "B", "startSeconds": null}]}}})");
    CHECK(list.sections.size() == 2);
    for (const auto& section : list.sections) CHECK(section.startSeconds == 0.0);
    MixcloudTrackInfo bare;
    MixcloudSection bareSection;
    CHECK(bare.duration == 0.0 && bareSection.startSeconds == 0.0);
}

// Values that are not quite as expected
TEST(oddValues) {
    CHECK(!MixcloudParser::parseSearchResponse(R"({"errors": null, "data": {}})").has_value());  // errors: null is an error
    CHECK(!MixcloudParser::parseSearchResponse(R"({"no": 1})").has_value());
    CHECK(!MixcloudParser::parseSearchResponse("{\"a\": \"\xff\"}").has_value());
    CHECK_EQ(MixcloudParser::parseTracklistResponse("").errorMessage, "Failed to parse JSON response");
    CHECK_EQ(MixcloudParser::parseTracklistResponse(R"({"no": 1})").errorMessage, "Cloudcast not found");
    auto list = MixcloudParser::parseTracklistResponse(R"({"data": {"cloudcastLookup": {"name": "\uFEFFA\u0000B",
        "sections": [{"songName": "\u0000", "startSeconds": true}, {"songName": 5}, 7]}}})");
    CHECK_EQ(list.cloudcastName, "A");
    CHECK(list.sections.size() == 1 && list.sections[0].songName.empty() && list.sections[0].startSeconds == 1.0);  // a NUL is a text
    CHECK(contains(MixcloudParser::buildTracklistQuery("\xff", "s"), "username:\\\"(null)\\\""));  // a user that isn't UTF-8
    CHECK(contains(decodedOnce(MixcloudParser::buildSearchQuery(std::string("\xEF\xBB\xBF" "a\0b", 6), 1)), "(term:\"a\")"));
    CHECK(contains(decodedOnce(MixcloudParser::buildSearchQuery("a\"\u0301", 1)), "(term:\"a\"\u0301\")"));  // a quote with an accent on it isn't escaped
}

// Defects, kept as they are
TEST(defects) {
    CHECK(raises([] { MixcloudParser::parseSearchResponse(R"({"data": null})"); }));
    CHECK(raises([] { MixcloudParser::parseTracklistResponse(R"({"data": null})"); }));
    CHECK(raises([] { MixcloudParser::parseSearchResponse(R"({"data": [1]})"); }));  // so does an array
    CHECK(raises([] { MixcloudParser::parseTracklistResponse(R"({"data": 5})"); }));
    std::string body = MixcloudParser::buildTracklistQuery("dj\"1", "a\\b");
    CHECK(contains(body, "username:\\\"dj\"1\\\""));  // a quote in the name isn't escaped
    CHECK(contains(body, "slug:\\\"a\\b\\\""));
}
