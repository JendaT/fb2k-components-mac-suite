#include "cloud_streamer/MixcloudAPI.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::cloud_streamer;

namespace {
using Answer = Result<HttpResponse>;
std::shared_ptr<FakeHttp> http;

MixcloudAPI& next(Answer answer) {
    http = std::make_shared<FakeHttp>([answer](const HttpRequest&) { return answer; });
    static std::unique_ptr<MixcloudAPI> api;
    api = std::make_unique<MixcloudAPI>(http);
    return *api;
}
HttpRequest last() { return http->requests().back(); }
std::string headerOf(const char* name) { return std::string(header(last().headers, name)); }
// As the Mac's client says it: NSURLError's number, and the system's words after the address.
Error system(ErrorKind kind, int code) { return {kind, code, "https://app.mixcloud.com/graphql: The system's words."}; }

const char* const kFound = R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": [
    {"node": {"name": "Mix One", "slug": "mix-one", "audioLength": 3600, "owner": {"username": "dj-one", "displayName": "DJ One"}}}]}}}}}})";
const char* const kTracklist = R"({"data": {"cloudcastLookup": {"name": "Mix One", "owner": {"displayName": "DJ One"},
    "sections": [{"startSeconds": 0, "songName": "First", "artistName": "A"}]}}})";
const char* const kAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";
}

TEST(client) { CHECK(MixcloudAPI::httpOptions().cookies && MixcloudAPI::httpOptions().diskCache); }

TEST(searchRequest) {
    const MixcloudSearchResult r = next(FakeHttp::text(200, kFound)).search("řeka & co", 7, nullptr, 9);
    CHECK_EQ(http->requests().size(), 1);
    CHECK_EQ(last().url, "https://app.mixcloud.com/graphql?query=" + MixcloudParser::buildSearchQuery("řeka & co", 7));
    CHECK_EQ(last().method, "GET");
    CHECK_EQ(headerOf("User-Agent"), kAgent);
    CHECK_EQ(headerOf("Origin"), "https://www.mixcloud.com");
    CHECK_EQ(headerOf("Referer"), "https://www.mixcloud.com/");
    CHECK(last().idleTimeout == Millis(9000) && last().totalTimeout == Millis(9000));
    CHECK(r.success && r.error == JLCloudError::None && !r.networkDown && r.errorMessage.empty());
    CHECK(r.tracks.size() == 1 && r.tracks[0].name == "Mix One" && r.tracks[0].username == "dj-one");
}

TEST(searchRefusedBeforeAnyRequest) {
    MixcloudAPI& api = next(FakeHttp::text(200, kFound));
    MixcloudSearchResult r = api.search("");
    CHECK(!r.success && r.error == JLCloudError::SearchNoResults);
    CHECK_EQ(r.errorMessage, "Empty search query");
    r = api.search("\xff");
    CHECK(!r.success && r.error == JLCloudError::NetworkError);
    CHECK_EQ(r.errorMessage, "Failed to encode the search text");
    std::atomic<bool> abort{true};
    r = api.search("a", 50, &abort);
    CHECK(!r.success && r.error == JLCloudError::SearchCancelled);
    CHECK_EQ(r.errorMessage, "Search cancelled");
    CHECK_EQ(http->requests().size(), 0);
}

TEST(searchStatus) {
    const auto check = [](HttpResponse answer, JLCloudError error, const std::string& message) {
        const MixcloudSearchResult r = next(std::move(answer)).search("a");
        CHECK(!r.success && !r.networkDown && r.tracks.empty());
        CHECK_EQ(r.error, error);
        CHECK_EQ(r.errorMessage, message);
    };
    check(FakeHttp::text(429, ""), JLCloudError::RateLimited, "HTTP error: 429");
    check(FakeHttp::text(500, kFound), JLCloudError::NetworkError, "HTTP error: 500");
    check(FakeHttp::text(204, ""), JLCloudError::NetworkError, "HTTP error: 204");
    check(FakeHttp::text(200, "not json"), JLCloudError::NetworkError, "Failed to parse search response");
    check(FakeHttp::text(200, ""), JLCloudError::NetworkError, "Failed to parse search response");
}

TEST(searchErrors) {
    const auto check = [](Error answer, JLCloudError error, bool down, const std::string& message) {
        const MixcloudSearchResult r = next(std::move(answer)).search("a");
        CHECK(!r.success);
        CHECK_EQ(r.error, error);
        CHECK_EQ(r.networkDown, down);
        CHECK_EQ(r.errorMessage, message);
    };
    const std::string words = "The system's words.";
    check(system(ErrorKind::Unreachable, -1009), JLCloudError::NetworkError, true, words);    // no connection
    check(system(ErrorKind::Unreachable, -1005), JLCloudError::NetworkError, true, words);    // lost
    check(system(ErrorKind::Unreachable, -1020), JLCloudError::NetworkError, true, words);    // no data allowed
    check(system(ErrorKind::Unreachable, -1018), JLCloudError::NetworkError, true, words);    // roaming off
    check(system(ErrorKind::Unreachable, -1003), JLCloudError::NetworkError, false, words);   // no such host
    check(system(ErrorKind::Unreachable, -1004), JLCloudError::NetworkError, false, words);   // the host refuses
    check(system(ErrorKind::Failed, -1200), JLCloudError::NetworkError, false, words);        // no secure connection
    check(system(ErrorKind::Timeout, -1001), JLCloudError::SearchTimeout, false, words);
    check({ErrorKind::Timeout, 0, "https://app.mixcloud.com/graphql"}, JLCloudError::SearchTimeout, false, "Search timed out");
    check(system(ErrorKind::Cancelled, -999), JLCloudError::SearchCancelled, false, "Search cancelled");
    check({ErrorKind::Failed, 0, "https://app.mixcloud.com/graphql"}, JLCloudError::NetworkError, false, "Request failed");
}

TEST(searchStopped) {
    std::atomic<bool> abort{false};
    MixcloudAPI& api = next(FakeHttp::text(200, kFound));
    http->setAnswer([&](const HttpRequest&) { abort = true; return Answer(FakeHttp::text(200, kFound)); });
    const MixcloudSearchResult r = api.search("a", 50, &abort);
    CHECK(!r.success && r.error == JLCloudError::SearchCancelled);
    CHECK_EQ(r.errorMessage, "Search cancelled");
}

TEST(tracklistRequest) {
    const MixcloudTracklistResult r = next(FakeHttp::text(200, kTracklist)).fetchTracklist("dj-one", "mix-one");
    CHECK_EQ(http->requests().size(), 1);
    CHECK_EQ(last().url, "https://app.mixcloud.com/graphql");
    CHECK_EQ(last().method, "POST");
    const Bytes body = last().body;
    CHECK_EQ(std::string(body.begin(), body.end()), MixcloudParser::buildTracklistQuery("dj-one", "mix-one"));
    CHECK_EQ(headerOf("User-Agent"), kAgent);
    CHECK_EQ(headerOf("Origin"), "https://www.mixcloud.com");
    CHECK_EQ(headerOf("Referer"), "https://www.mixcloud.com/");
    CHECK_EQ(headerOf("Content-Type"), "application/json");
    CHECK(last().idleTimeout == Millis(30000) && last().totalTimeout == Millis(0));
    CHECK(r.success && r.uploaderName == "DJ One" && r.sections.size() == 1 && r.sections[0].songName == "First");
}

TEST(tracklistErrors) {
    const auto check = [](Answer answer, const std::string& message) {
        const MixcloudTracklistResult r = next(std::move(answer)).fetchTracklist("dj-one", "mix-one");
        CHECK(!r.success && r.sections.empty());
        CHECK_EQ(r.errorMessage, message);
    };
    check(FakeHttp::text(429, ""), "HTTP error: 429");
    check(system(ErrorKind::Cancelled, -999), "Fetch cancelled");
    check(system(ErrorKind::Timeout, -1001), "The system's words.");
    check(Error{ErrorKind::Timeout, 0, "https://app.mixcloud.com/graphql"}, "The request timed out.");
    check(system(ErrorKind::Unreachable, -1009), "The system's words.");
    MixcloudAPI& api = next(FakeHttp::text(200, kTracklist));
    CHECK_EQ(api.fetchTracklist("", "a").errorMessage, "Empty username or slug");
    CHECK_EQ(api.fetchTracklist("a", "").errorMessage, "Empty username or slug");
    std::atomic<bool> abort{true};
    CHECK_EQ(api.fetchTracklist("a", "b", &abort).errorMessage, "Fetch cancelled");
    CHECK_EQ(http->requests().size(), 0);
    abort = false;
    http->setAnswer([&](const HttpRequest&) { abort = true; return Answer(FakeHttp::text(200, kTracklist)); });
    CHECK_EQ(api.fetchTracklist("a", "b", &abort).errorMessage, "Fetch cancelled");
}
