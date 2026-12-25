//
//  DashCacheTests.mm
//  foo_jl_tidal_mac
//
//  The DASH cache on real threads and NSURLSession, with an NSURLProtocol
//  stub for the network: one download per track and quality, segments in
//  order, retries, readers during the download, and who can stop it.
//

#import "TestHarness.h"
#import "../src/Integration/TidalDashCache.h"
#import <objc/runtime.h>
#include "tidal/TidalLog.h"
#include <algorithm>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

using jl::tidal::Quality;

// The harness's own wants a message each time.
#undef CHECK
#define CHECK(condition, ...) check((condition), __LINE__, #condition " " __VA_ARGS__)
static void check(bool passed, int line, const char *what) {
    ++g_checks;
    if (passed) return;
    ++g_failures;
    printf("FAIL [DashCacheTests.mm:%d] %s\n", line, what);
}

#pragma mark - The network

struct Reply {
    enum { Answer, Hold, Fail } kind = Answer;
    int status = 200;
    std::string body;
    NSInteger errorCode = 0;
};

static std::mutex g_lock;
static std::vector<std::string> g_requests;  // "t1/0", in arrival order
static std::vector<std::string> g_stopped;   // held requests that were cancelled
static std::map<std::string, NSURLProtocol *> g_held;
static std::function<Reply(const std::string &segment, int time)> g_responder;
static NSURLSessionConfiguration *g_configuration;

// "https://cdn.example/t1/0.mp4?token=secret" is "t1/0".
static std::string segmentOf(NSURLRequest *request) {
    NSString *path = request.URL.path.stringByDeletingPathExtension;
    return path.length ? std::string([path substringFromIndex:1].UTF8String) : std::string();
}

@interface SegmentProtocol : NSURLProtocol
- (void)answer:(const Reply &)reply;
@end

@implementation SegmentProtocol {
    CFRunLoopRef _runLoop;  // the loading thread's; client calls must happen there
    BOOL _finished;
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }

- (void)startLoading {
    _runLoop = CFRunLoopGetCurrent();
    const std::string segment = segmentOf(self.request);
    Reply reply;
    {
        const std::lock_guard lock(g_lock);
        const int time = (int)std::count(g_requests.begin(), g_requests.end(), segment);
        g_requests.push_back(segment);
        reply = g_responder(segment, time);
        if (reply.kind == Reply::Hold) g_held[segment] = self;
    }
    if (reply.kind != Reply::Hold) [self answer:reply];
}

- (void)answer:(const Reply &)reply {
    if (_finished) return;
    _finished = YES;
    if (reply.kind == Reply::Fail) {
        [self.client URLProtocol:self
                didFailWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                     code:reply.errorCode
                                                 userInfo:@{NSLocalizedDescriptionKey: @"The line is down."}]];
        return;
    }
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                                              statusCode:reply.status
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:@{@"Content-Type": @"audio/mp4"}];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    if (!reply.body.empty()) {
        [self.client URLProtocol:self didLoadData:[NSData dataWithBytes:reply.body.data() length:reply.body.size()]];
    }
    [self.client URLProtocolDidFinishLoading:self];
}

- (void)stopLoading {
    if (_finished) return;
    _finished = YES;
    const std::lock_guard lock(g_lock);
    const std::string segment = segmentOf(self.request);
    if (g_held[segment] == self) g_held.erase(segment);
    g_stopped.push_back(segment);
}

- (void)answerSoon:(Reply)reply {
    CFRunLoopPerformBlock(_runLoop, kCFRunLoopCommonModes, ^{ [self answer:reply]; });
    CFRunLoopWakeUp(_runLoop);
}
@end

// The session of the cache is its own and ephemeral: every such configuration
// gets the stub.
@implementation NSURLSessionConfiguration (Stubbed)
+ (NSURLSessionConfiguration *)stubbedEphemeral {
    NSURLSessionConfiguration *configuration = [self stubbedEphemeral];  // the original, once exchanged
    configuration.protocolClasses = @[[SegmentProtocol class]];
    g_configuration = configuration;
    return configuration;
}
@end

static void reset(std::function<Reply(const std::string &, int)> responder) {
    const std::lock_guard lock(g_lock);
    g_requests.clear();
    g_stopped.clear();
    g_held.clear();
    g_responder = std::move(responder);
}
static Reply hold(const std::string &, int) { return {.kind = Reply::Hold}; }
static Reply body(std::string text) { return {.body = std::move(text)}; }
static Reply status(int code) { return {.status = code}; }

static size_t requestCount() { const std::lock_guard lock(g_lock); return g_requests.size(); }
static std::vector<std::string> sorted(std::vector<std::string> v) { std::sort(v.begin(), v.end()); return v; }
static std::vector<std::string> requested() { const std::lock_guard lock(g_lock); return sorted(g_requests); }
static std::vector<std::string> stopped() { const std::lock_guard lock(g_lock); return sorted(g_stopped); }

#pragma mark - Waiting

// Long, for a busy machine: only a failure takes it.
static bool eventually(const std::function<bool()> &done, double seconds = 60) {
    const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    while (!done()) {
        if (CFAbsoluteTimeGetCurrent() > end) return false;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    return true;
}
/// For what must not happen.
static void settle() { std::this_thread::sleep_for(std::chrono::milliseconds(400)); }

static bool release(const std::string &segment, Reply reply) {
    SegmentProtocol *held = nil;
    if (!eventually([&] {
            const std::lock_guard lock(g_lock);
            const auto it = g_held.find(segment);
            if (it == g_held.end()) return false;
            held = (SegmentProtocol *)it->second;
            g_held.erase(it);
            return true;
        })) return false;
    [held answerSoon:reply];
    return true;
}

#pragma mark - The log

static std::vector<std::string> g_log;
static void keepLine(jl::tidal::LogLevel, const char *line) {
    const std::lock_guard lock(g_lock);
    g_log.emplace_back(line);
}
static int logged(const std::string &part) {
    const std::lock_guard lock(g_lock);
    return (int)std::count_if(g_log.begin(), g_log.end(), [&](const std::string &l) { return l.find(part) != std::string::npos; });
}
static void clearLog() { const std::lock_guard lock(g_lock); g_log.clear(); }

#pragma mark - The cache

static const std::function<bool()> kNever = [] { return false; };

static std::optional<std::string> text(NSData *data) {
    if (!data) return std::nullopt;
    return std::string((const char *)data.bytes, data.length);
}
static JLTidalQuality mac(Quality quality) { return JLTidalQualityFromCore(quality); }

struct Seen {
    std::string bytes;
    bool complete = false, failed = false;
};

struct Stream {
    JLTidalDashStream *stream = nil;
    explicit operator bool() const { return stream != nil; }
    Seen look() const {
        __block Seen seen;
        [stream withBytes:^(const uint8_t *bytes, NSUInteger length, BOOL complete, BOOL failed) {
            seen = {std::string((const char *)bytes, length), (bool)complete, (bool)failed};
        }];
        return seen;
    }
    std::optional<std::string> wait(const std::function<bool()> &cancelled = kNever) const {
        return text([stream waitForBlobWithCancel:^BOOL{ return cancelled(); }]);
    }
    void close() const { [stream close]; }
};

struct Track {
    std::string id;
    int segments = 1;
    Quality quality = Quality::Lossless;
    NSString *trackID() const { return @(id.c_str()); }
    NSString *media() const { return [NSString stringWithFormat:@"https://cdn.example/t%s/$Number$.mp4?token=secret", id.c_str()]; }
};

struct Cache {
    JLTidalDashCache *cache = [[JLTidalDashCache alloc] init];
    std::optional<std::string> cached(const Track &t) const { return text([cache cachedBlobForTrackID:t.trackID() quality:mac(t.quality)]); }
    void prefetch(const Track &t) const {
        [cache prefetchTrackID:t.trackID() quality:mac(t.quality) mediaTemplate:t.media() segmentCount:t.segments];
    }
    std::optional<std::string> blob(const Track &t, const std::function<bool()> &cancelled = kNever) const {
        return text([cache blobForTrackID:t.trackID() quality:mac(t.quality) mediaTemplate:t.media() segmentCount:t.segments
                              isCancelled:^BOOL{ return cancelled(); }]);
    }
    Stream open(const Track &t) const {
        return {[cache openStreamForTrackID:t.trackID() quality:mac(t.quality) mediaTemplate:t.media() segmentCount:t.segments]};
    }
    void abandonExcept(const Track &t) const { [cache abandonPrefetchesExceptTrackID:t.trackID() quality:mac(t.quality)]; }
    void shutdown() const { [cache shutdown]; }
};

#pragma mark - Tests

using List = std::vector<std::string>;

static void testOrder() {
    const Cache cache;
    const Track track{"1", 6};
    reset(hold);
    clearLog();
    const Stream stream = cache.open(track);
    CHECK(bool(stream));
    CHECK(eventually([] { return requestCount() == 4; }), "four at once");
    settle();
    CHECK(requested() == (List{"t1/0", "t1/1", "t1/2", "t1/3"}), "the first four, and no more");
    CHECK(g_configuration.timeoutIntervalForRequest == 30);
    CHECK(g_configuration.timeoutIntervalForResource == 120);
    CHECK(g_configuration.HTTPMaximumConnectionsPerHost == 6);

    CHECK(release("t1/2", body("CC")));
    CHECK(eventually([] { return requestCount() == 5; }), "an answer makes room for the next");
    settle();
    Seen seen = stream.look();
    CHECK(seen.bytes.empty() && !seen.complete && !seen.failed, "a later segment waits for the earlier ones");
    CHECK(release("t1/0", body("A")));
    CHECK(eventually([&] { return stream.look().bytes == "A"; }));
    CHECK(release("t1/1", body("BBB")));
    CHECK(eventually([&] { return stream.look().bytes == "ABBBCC"; }));
    CHECK(!stream.wait([] { return true; }), "a reader that gives up");
    CHECK(!cache.cached(track));
    for (const char *rest : {"t1/5", "t1/4"}) CHECK(release(rest, body(rest)));
    CHECK(!stream.look().complete);
    CHECK(release("t1/3", body("D")));
    const std::string whole = "ABBBCCDt1/4t1/5";
    CHECK(stream.wait() == whole);
    seen = stream.look();
    CHECK(seen.bytes == whole && seen.complete && !seen.failed);

    CHECK(cache.cached(track) == whole);
    CHECK(cache.blob(track) == whole);
    CHECK(!cache.open(track), "no stream for a track that is all there");
    CHECK(requestCount() == 6, "nothing is asked for twice");
    CHECK(logged("[Tidal] DASH assembled 1: 6 segments, 0.0 MB in ") == 1);
}

static void testOneDownloadForAll() {
    const Cache cache;
    const Track track{"2", 2};
    Track high = track;
    high.quality = Quality::HiRes;
    reset(hold);
    cache.prefetch(track);
    const Stream stream = cache.open(track);
    std::optional<std::string> fromBlob;
    std::thread waiting([&] { fromBlob = cache.blob(track); });
    CHECK(eventually([] { return requestCount() == 2; }));
    settle();
    CHECK(requestCount() == 2, "one download serves a prefetch, a stream and a wait");
    CHECK(release("t2/0", body("x")));
    CHECK(release("t2/1", body("y")));
    waiting.join();
    CHECK(fromBlob == "xy");
    CHECK(stream.wait() == "xy");

    CHECK(!cache.cached(high), "another quality is another recording");
    reset([](const std::string &, int) { return body("h"); });
    CHECK(cache.blob(high) == "hh");
    CHECK(cache.cached(track) == "xy");
}

static void testRetries() {
    const Cache cache;
    reset([](const std::string &, int time) { return time == 0 ? status(500) : time == 1 ? status(429) : body("ok"); });
    const CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
    CHECK(cache.blob({"3"}) == "ok");
    CHECK(CFAbsoluteTimeGetCurrent() - started >= 1.45, "waits of 0.5 and 1 s");
    CHECK(requestCount() == 3);

    clearLog();
    reset([](const std::string &, int) { return Reply{.kind = Reply::Fail, .errorCode = NSURLErrorNetworkConnectionLost}; });
    CHECK(!cache.blob({"4"}));
    CHECK(requestCount() == 3);
    CHECK(logged("[Tidal] DASH GET 0.mp4?token=secret → The line is down. (after 3 attempts)") == 1);
    CHECK(logged("[Tidal] DASH segment 1 of 1 failed for 4") == 1);

    clearLog();
    reset([](const std::string &, int time) { return time < 2 ? status(503) : status(599); });
    CHECK(!cache.blob({"5"}));
    CHECK(requestCount() == 3);
    CHECK(logged("→ HTTP 599 (after 3 attempts)") == 1);

    for (int code : {403, 404, 304, 600}) {
        clearLog();
        reset([code](const std::string &, int) { return status(code); });
        CHECK(!cache.blob({"6"}));
        CHECK(requestCount() == 1, "an answer that is no hiccup");
        CHECK(logged("→ HTTP " + std::to_string(code) + " (after 1 attempt)") == 1);
    }
    reset([](const std::string &, int) { return status(204); });
    clearLog();
    CHECK(cache.blob({"6"}).value_or("").empty(), "nothing in it");
    CHECK(!cache.cached({"6"}));
    CHECK(logged("failed for 6") == 0);
}

static void testFailureWhileReading() {
    const Cache cache;
    const Track track{"7", 3};
    reset(hold);
    clearLog();
    const Stream stream = cache.open(track);
    CHECK(release("t7/0", body("first")));
    CHECK(eventually([&] { return stream.look().bytes == "first"; }));
    CHECK(release("t7/1", status(404)));
    CHECK(!stream.wait());
    const Seen seen = stream.look();
    CHECK(seen.failed && !seen.complete);
    CHECK(seen.bytes == "first", "what had come stays readable");
    CHECK(eventually([] { return stopped() == List{"t7/2"}; }), "the others are stopped");
    CHECK(logged("[Tidal] DASH segment 2 of 3 failed for 7") == 1);
    CHECK(logged("DASH assembled") == 0);
    CHECK(!cache.cached(track));

    reset([](const std::string &, int) { return body("z"); });
    CHECK(cache.blob(track) == "zzz", "the next one starts again");
}

static void testNobodyWaits() {
    const Cache cache;
    const Track track{"8", 2};
    reset(hold);
    clearLog();
    const Stream first = cache.open(track), second = cache.open(track);
    CHECK(eventually([] { return requestCount() == 2; }));
    first.close();
    first.close();
    settle();
    CHECK(stopped().empty(), "closed twice, given back once");
    second.close();
    CHECK(eventually([] { return stopped().size() == 2; }));

    // Back on the track: the stopped download isn't joined.
    const Stream again = cache.open(track);
    CHECK(bool(again));
    CHECK(eventually([] { return requestCount() == 4; }));
    CHECK(release("t8/0", body("1")));
    CHECK(release("t8/1", body("2")));
    CHECK(again.wait() == "12");
    CHECK(eventually([&] { return second.look().failed; }));
    CHECK(!second.wait());
    CHECK(logged("failed for") == 0 && logged("DASH GET") == 0, "no error for what was stopped");

    // A wait that is given up, without and with a prefetch behind it.
    const Track other{"9", 1};
    reset(hold);
    CHECK(!cache.blob(other, [] { return requestCount() == 1; }));
    CHECK(eventually([] { return stopped() == List{"t9/0"}; }));
    reset(hold);
    cache.prefetch(other);
    CHECK(!cache.blob(other, [] { return requestCount() == 1; }));
    settle();
    CHECK(stopped().empty());
    CHECK(release("t9/0", body("kept")));
    CHECK(eventually([&] { return cache.cached(other) == "kept"; }));

    // A handle that goes away is closed.
    reset(hold);
    @autoreleasepool {
        const Stream gone = cache.open({"10"});
        CHECK(eventually([] { return requestCount() == 1; }));
    }
    CHECK(eventually([] { return stopped() == List{"t10/0"}; }));
}

static void testStalePrefetches() {
    const Cache cache;
    reset(hold);
    clearLog();
    cache.prefetch({"11"});
    cache.prefetch({"12"});
    const Stream playing = cache.open({"13"});
    cache.prefetch({"13"});
    CHECK(eventually([] { return requestCount() == 3; }));

    // The playing track is opened a second time: what follows it stays.
    cache.abandonExcept({"13"});
    settle();
    CHECK(stopped().empty());
    CHECK(logged("stale prefetch") == 0);

    cache.abandonExcept({"14"});
    CHECK(eventually([] { return stopped() == (List{"t11/0", "t12/0"}); }));
    CHECK(logged("[Tidal] Cancelled 2 stale prefetch(es) for a cold track open") == 1);
    settle();
    CHECK(stopped().size() == 2, "one that somebody reads goes on");
    cache.abandonExcept({"14"});
    settle();
    CHECK(logged("stale prefetch") == 1, "nothing left to stop");
    CHECK(release("t13/0", body("p")));
    CHECK(playing.wait() == "p");
}

static void testShutdown() {
    const Cache cache;
    reset([](const std::string &segment, int) { return segment == "t15/0" ? body("old") : Reply{.kind = Reply::Hold}; });
    CHECK(cache.blob({"15"}) == "old");
    const Stream stream = cache.open({"16"});
    std::optional<std::string> fromBlob = "not yet";
    std::thread waiting([&] { fromBlob = cache.blob({"16"}); });
    CHECK(eventually([] { return requestCount() == 2; }));
    settle();
    cache.shutdown();
    waiting.join();
    CHECK(!fromBlob);
    CHECK(!stream.wait());
    CHECK(stream.look().failed);
    CHECK(eventually([] { return stopped() == List{"t16/0"}; }));
    CHECK(!cache.cached({"15"}));

    reset(hold);
    cache.prefetch({"17"});
    CHECK(!cache.open({"17"}));
    CHECK(!cache.blob({"17"}));
    settle();
    CHECK(requestCount() == 0);
}

static void testNothingToFetch() {
    const Cache cache;
    reset(hold);
    for (const Track &track : {Track{""}, Track{"18", 0}, Track{"18", -1}}) {
        cache.prefetch(track);
        CHECK(!cache.open(track));
        CHECK(!cache.blob(track));
        CHECK(!cache.cached(track));
    }
    settle();
    CHECK(requestCount() == 0);
}

int main() {
    @autoreleasepool {
        method_exchangeImplementations(class_getClassMethod([NSURLSessionConfiguration class], @selector(ephemeralSessionConfiguration)),
                                       class_getClassMethod([NSURLSessionConfiguration class], @selector(stubbedEphemeral)));
        jl::tidal::setLogBackend(keepLine);
        jl::tidal::debugLoggingCacheRef() = true;
        testOrder();
        testOneDownloadForAll();
        testRetries();
        testFailureWhileReading();
        testNobodyWaits();
        testStalePrefetches();
        testShutdown();
        testNothingToFetch();
    }
    return testHarnessFinish("DashCache");
}
