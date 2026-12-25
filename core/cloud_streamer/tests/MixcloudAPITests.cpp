#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "common/Url.h"
#include "../src/Services/MixcloudAPI.h"
#include <functional>
#include <mutex>
#include <thread>

using namespace cloud_streamer;

// Answers every request of this program in place of the network.
struct Answer {
    int status = 200;
    std::string body;
    NSInteger error = 0;                                           // of NSURLErrorDomain
    std::function<bool()> hold;                                    // as long as it says so
};
static std::mutex guard;
static Answer answer;
static std::vector<NSURLRequest*> asked;

@interface StubProtocol : NSURLProtocol
@property (atomic) BOOL stopped;
@end
@implementation StubProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest*)request { return YES; }
+ (NSURLRequest*)canonicalRequestForRequest:(NSURLRequest*)request { return request; }
- (void)startLoading {
    Answer a;
    { std::lock_guard<std::mutex> lock(guard); a = answer; asked.push_back(self.request); }
    if (a.hold && a.hold()) return;                                // never answered
    if (a.error) {
        [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:a.error
                                                                        userInfo:@{NSLocalizedDescriptionKey: @"The system's words."}]];
        return;
    }
    NSHTTPURLResponse* r = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:a.status HTTPVersion:@"HTTP/1.1" headerFields:@{}];
    [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[NSData dataWithBytes:a.body.data() length:a.body.size()]];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading { self.stopped = YES; }
@end
static const BOOL registered = [NSURLProtocol registerClass:StubProtocol.class];

static MixcloudAPI& api() { return MixcloudAPI::shared(); }
static void next(Answer a) { std::lock_guard<std::mutex> lock(guard); answer = std::move(a); asked.clear(); }
static size_t count() { std::lock_guard<std::mutex> lock(guard); return asked.size(); }
static NSURLRequest* last() { std::lock_guard<std::mutex> lock(guard); return asked.back(); }
static std::string headerOf(NSString* name) { return [last() valueForHTTPHeaderField:name].UTF8String ?: ""; }
static std::string bodyOf(NSURLRequest* request) {
    if (request.HTTPBody) return std::string((const char*)request.HTTPBody.bytes, request.HTTPBody.length);
    std::string out;
    NSInputStream* stream = request.HTTPBodyStream;
    [stream open];
    uint8_t part[4096];
    for (NSInteger n; (n = [stream read:part maxLength:sizeof part]) > 0;) out.append((const char*)part, (size_t)n);
    [stream close];
    return out;
}

static const char* const kFound = R"({"data": {"viewer": {"search": {"searchQuery": {"cloudcasts": {"edges": [
    {"node": {"name": "Mix One", "slug": "mix-one", "audioLength": 3600, "owner": {"username": "dj-one", "displayName": "DJ One"}}}]}}}}}})";
static const char* const kTracklist = R"({"data": {"cloudcastLookup": {"name": "Mix One", "owner": {"displayName": "DJ One"},
    "sections": [{"startSeconds": 0, "songName": "First", "artistName": "A"}]}}})";
static const char* const kAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

TEST(searchRequest) {
    CHECK(registered);
    next({.body = kFound});
    const MixcloudSearchResult r = api().search("řeka & co", 7, nullptr, 9);
    CHECK_EQ(count(), 1);
    CHECK_EQ(std::string(last().URL.absoluteString.UTF8String), "https://app.mixcloud.com/graphql?query=" + MixcloudParser::buildSearchQuery("řeka & co", 7));
    CHECK_EQ(std::string(last().HTTPMethod.UTF8String), "GET");
    CHECK_EQ(headerOf(@"User-Agent"), kAgent);
    CHECK_EQ(headerOf(@"Origin"), "https://www.mixcloud.com");
    CHECK_EQ(headerOf(@"Referer"), "https://www.mixcloud.com/");
    CHECK_EQ(last().timeoutInterval, 9.0);
    CHECK(r.success && r.error == JLCloudError::None && !r.networkDown && r.errorMessage.empty());
    CHECK(r.tracks.size() == 1 && r.tracks[0].name == "Mix One" && r.tracks[0].username == "dj-one");
}

TEST(searchRefusedBeforeAnyRequest) {
    next({.body = kFound});
    MixcloudSearchResult r = api().search("");
    CHECK(!r.success && r.error == JLCloudError::SearchNoResults);
    CHECK_EQ(r.errorMessage, "Empty search query");
    r = api().search("\xff");
    CHECK(!r.success && r.error == JLCloudError::NetworkError);
    CHECK_EQ(r.errorMessage, "Failed to encode the search text");
    std::atomic<bool> abort{true};
    r = api().search("a", 50, &abort);
    CHECK(!r.success && r.error == JLCloudError::SearchCancelled);
    CHECK_EQ(r.errorMessage, "Search cancelled");
    CHECK_EQ(count(), 0);
}

TEST(searchStatus) {
    const auto check = [](Answer a, JLCloudError error, const std::string& message) {
        next(std::move(a));
        const MixcloudSearchResult r = api().search("a");
        CHECK(!r.success && !r.networkDown && r.tracks.empty());
        CHECK_EQ(r.error, error);
        CHECK_EQ(r.errorMessage, message);
    };
    check({.status = 429}, JLCloudError::RateLimited, "HTTP error: 429");
    check({.status = 500, .body = kFound}, JLCloudError::NetworkError, "HTTP error: 500");
    check({.status = 204}, JLCloudError::NetworkError, "HTTP error: 204");
    check({.body = "not json"}, JLCloudError::NetworkError, "Failed to parse search response");
    check({.body = ""}, JLCloudError::NetworkError, "Failed to parse search response");
}

TEST(searchErrors) {
    const auto check = [](NSInteger code, JLCloudError error, bool down, const std::string& message) {
        next({.error = code});
        const MixcloudSearchResult r = api().search("a");
        CHECK(!r.success);
        CHECK_EQ(r.error, error);
        CHECK_EQ(r.networkDown, down);
        CHECK_EQ(r.errorMessage, message);
    };
    const std::string words = "The system's words.";
    check(NSURLErrorNotConnectedToInternet, JLCloudError::NetworkError, true, words);
    check(NSURLErrorNetworkConnectionLost, JLCloudError::NetworkError, true, words);
    check(NSURLErrorDataNotAllowed, JLCloudError::NetworkError, true, words);
    check(NSURLErrorInternationalRoamingOff, JLCloudError::NetworkError, true, words);
    check(NSURLErrorCannotFindHost, JLCloudError::NetworkError, false, words);
    check(NSURLErrorCannotConnectToHost, JLCloudError::NetworkError, false, words);
    check(NSURLErrorSecureConnectionFailed, JLCloudError::NetworkError, false, words);
    check(NSURLErrorTimedOut, JLCloudError::SearchTimeout, false, words);
    check(NSURLErrorCancelled, JLCloudError::SearchCancelled, false, "Search cancelled");
}

TEST(searchStopped) {
    std::atomic<bool> abort{false};
    next({.hold = [&] { abort = true; return true; }});
    MixcloudSearchResult r = api().search("a", 50, &abort);
    CHECK(!r.success && r.error == JLCloudError::SearchCancelled);
    CHECK_EQ(r.errorMessage, "Search cancelled");
    next({.hold = [] { return true; }});
    r = api().search("a", 50, nullptr, 1);
    CHECK(!r.success && r.error == JLCloudError::SearchTimeout && !r.networkDown);
    CHECK_EQ(r.errorMessage.empty(), false);
}

TEST(tracklistRequest) {
    next({.body = kTracklist});
    const MixcloudTracklistResult r = api().fetchTracklist("dj-one", "mix-one");
    CHECK_EQ(count(), 1);
    CHECK_EQ(std::string(last().URL.absoluteString.UTF8String), "https://app.mixcloud.com/graphql");
    CHECK_EQ(std::string(last().HTTPMethod.UTF8String), "POST");
    CHECK_EQ(bodyOf(last()), MixcloudParser::buildTracklistQuery("dj-one", "mix-one"));
    CHECK_EQ(headerOf(@"User-Agent"), kAgent);
    CHECK_EQ(headerOf(@"Origin"), "https://www.mixcloud.com");
    CHECK_EQ(headerOf(@"Referer"), "https://www.mixcloud.com/");
    CHECK_EQ(headerOf(@"Content-Type"), "application/json");
    CHECK_EQ(last().timeoutInterval, 30.0);
    CHECK(r.success && r.uploaderName == "DJ One" && r.sections.size() == 1 && r.sections[0].songName == "First");
}

TEST(tracklistErrors) {
    const auto check = [](Answer a, const std::string& message) {
        next(std::move(a));
        const MixcloudTracklistResult r = api().fetchTracklist("dj-one", "mix-one");
        CHECK(!r.success && r.sections.empty());
        CHECK_EQ(r.errorMessage, message);
    };
    check({.status = 429}, "HTTP error: 429");
    check({.error = NSURLErrorCancelled}, "Fetch cancelled");
    check({.error = NSURLErrorTimedOut}, "The system's words.");
    check({.error = NSURLErrorNotConnectedToInternet}, "The system's words.");
    next({.body = kTracklist});
    CHECK_EQ(api().fetchTracklist("", "a").errorMessage, "Empty username or slug");
    CHECK_EQ(api().fetchTracklist("a", "").errorMessage, "Empty username or slug");
    std::atomic<bool> abort{true};
    CHECK_EQ(api().fetchTracklist("a", "b", &abort).errorMessage, "Fetch cancelled");
    CHECK_EQ(count(), 0);
    abort = false;
    next({.hold = [&] { abort = true; return true; }});
    CHECK_EQ(api().fetchTracklist("a", "b", &abort).errorMessage, "Fetch cancelled");
}
