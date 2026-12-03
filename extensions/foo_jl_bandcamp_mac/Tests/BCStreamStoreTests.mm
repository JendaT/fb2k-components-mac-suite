// TEST_DEPS: src/Services/BCStreamStore.mm
#import <Foundation/Foundation.h>
#include <atomic>
#include <chrono>
#include <map>
#include <mutex>
#include <set>
#include <thread>
#include <vector>
#include "TestHarness.h"
#include "../src/Services/BCStreamStore.h"

static const uint64_t kFileSize = 3000000;  // 12 blocks

static uint8_t ByteAt(uint64_t i) { return (uint8_t)((i * 31 + 7) & 0xff); }

static bool DataMatches(const bcblock::Data &d, uint64_t first) {
    if (!d || d->empty()) return false;
    for (size_t i = 0; i < d->size(); i += 997)
        if ((*d)[i] != ByteAt(first + i)) return false;
    return (*d).back() == ByteAt(first + d->size() - 1);
}

static double Now() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

static void SleepMs(int ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }

struct Step { BCResult result; NSInteger status; };

// Stands in for the server: deterministic bytes, scripted failures, counted calls.
@interface FakeSource : NSObject <BCStreamSource>
@property (nonatomic) int fetchDelayMs;
@property (nonatomic) long long linkLifetime;   // seconds from now
- (void)script:(std::vector<Step>)steps;
- (int)resolveCount;
- (int)fetchCount;
- (int)fetchCountForFirst:(uint64_t)first;
- (std::vector<std::string>)urls;
- (std::set<std::string>)songsFetched;
@end

@implementation FakeSource {
    std::mutex _m;
    std::vector<Step> _script;
    int _resolves, _fetches;
    std::map<uint64_t, int> _byFirst;
    std::vector<std::string> _urls;
    std::set<std::string> _songs;
}

- (instancetype)init {
    if ((self = [super init])) _linkLifetime = 4 * 3600;
    return self;
}
- (void)script:(std::vector<Step>)steps { std::lock_guard<std::mutex> l(_m); _script = steps; }
- (int)resolveCount { std::lock_guard<std::mutex> l(_m); return _resolves; }
- (int)fetchCount { std::lock_guard<std::mutex> l(_m); return _fetches; }
- (int)fetchCountForFirst:(uint64_t)first { std::lock_guard<std::mutex> l(_m); return _byFirst[first]; }
- (std::vector<std::string>)urls { std::lock_guard<std::mutex> l(_m); return _urls; }
- (std::set<std::string>)songsFetched { std::lock_guard<std::mutex> l(_m); return _songs; }

- (BCResult)resolveLinkForSong:(NSString *)songId url:(NSString **)url isCancelled:(BOOL (^)(void))cancelled {
    int n;
    { std::lock_guard<std::mutex> l(_m); n = ++_resolves; }
    NSString *clean = [songId stringByReplacingOccurrencesOfString:@":" withString:@""];
    long long ts = (long long)time(NULL) + _linkLifetime;
    *url = [NSString stringWithFormat:@"https://a.bcbits.com/s/%@-%d?ts=%lld", clean, n, ts];
    return BCResultOK;
}

- (BCResult)fetchURL:(NSString *)url first:(uint64_t)first last:(uint64_t)last data:(NSData **)data
           totalSize:(uint64_t *)size httpStatus:(NSInteger *)status isCancelled:(BOOL (^)(void))cancelled {
    *data = nil; *size = 0; *status = 0;
    Step step{BCResultOK, 206};
    bool scripted = false;
    {
        std::lock_guard<std::mutex> l(_m);
        _fetches++; _byFirst[first]++; _urls.push_back(url.UTF8String);
        NSRange a = [url rangeOfString:@"/s/"], b = [url rangeOfString:@"-" options:0 range:NSMakeRange(a.location, url.length - a.location)];
        _songs.insert([[url substringWithRange:NSMakeRange(a.location + 3, b.location - a.location - 3)] UTF8String]);
        if (!_script.empty()) { step = _script.front(); _script.erase(_script.begin()); scripted = true; }
    }
    for (int waited = 0; waited < _fetchDelayMs; waited += 10) {
        if (cancelled && cancelled()) return BCResultServerError;
        SleepMs(10);
    }
    if (scripted && !(step.result == BCResultOK && step.status == 206)) { *status = step.status; return step.result; }
    if (first >= kFileSize) { *status = 416; return BCResultServerError; }
    const uint64_t end = last < kFileSize ? last : kFileSize - 1;
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(end - first + 1)];
    uint8_t *p = (uint8_t *)d.mutableBytes;
    for (uint64_t i = first; i <= end; i++) p[i - first] = ByteAt(i);
    *data = d; *size = kFileSize; *status = 206;
    return BCResultOK;
}
@end

static BCStreamStore *MakeStore(FakeSource *src) {
    BCStreamStore *s = [[BCStreamStore alloc] initWithSource:src];
    s.retryDelay = 0.01;
    return s;
}

static BOOL (^kNever)(void) = ^BOOL { return NO; };

int main() {
    @autoreleasepool {
        g_context = "simultaneous requests share one download";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 100;
            BCStreamStore *store = MakeStore(src);
            uint64_t sz = 0;
            CHECK([store sizeForSong:@"t:1" size:&sz isCancelled:kNever], "size");  // learns size, caches block 0
            std::vector<std::thread> ts;
            std::atomic<int> good{0};
            for (int i = 0; i < 6; i++)
                ts.emplace_back([&] {
                    bcblock::Data d = [store blockForSong:@"t:1" index:3 isCancelled:kNever];
                    if (DataMatches(d, 3 * bcblock::kBlock)) good++;
                });
            for (auto &t : ts) t.join();
            CHECK_EQ(good.load(), 6, "every caller got the data");
            CHECK_EQ([src fetchCountForFirst:3 * bcblock::kBlock], 1, "one download for the block");
        }

        g_context = "403 renews the link once";
        {
            FakeSource *src = [FakeSource new];
            [src script:{{BCResultServerError, 403}}];
            BCStreamStore *store = MakeStore(src);
            bcblock::Data d = [store blockForSong:@"t:2" index:0 isCancelled:kNever];
            CHECK(DataMatches(d, 0), "succeeds after one renewal");
            CHECK_EQ([src resolveCount], 2, "link resolved twice");
        }
        {
            FakeSource *src = [FakeSource new];
            [src script:{{BCResultServerError, 410}}];
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:2" index:0 isCancelled:kNever] != nullptr, "410 renews too");
        }
        g_context = "a second 403 in a row fails";
        {
            FakeSource *src = [FakeSource new];
            [src script:{{BCResultServerError, 403}, {BCResultServerError, 403}, {BCResultServerError, 403}}];
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:3" index:0 isCancelled:kNever] == nullptr, "fails");
            CHECK_EQ([src resolveCount], 2, "renewed only once");
            CHECK_EQ([src fetchCount], 2, "no further tries");
        }

        g_context = "link near expiry";
        {
            FakeSource *src = [FakeSource new];
            src.linkLifetime = 100;
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:4" index:0 isCancelled:kNever] != nullptr, "first block");
            CHECK([store blockForSong:@"t:4" index:6 isCancelled:kNever] != nullptr, "second block");
            std::vector<std::string> urls = [src urls];
            CHECK(urls.size() >= 2 && urls[0] != urls[1], "a fresh link is used after the first");
            CHECK([src resolveCount] >= 2, "renewed before use");
        }
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            for (size_t i : {0, 5, 9}) [store blockForSong:@"t:4" index:i isCancelled:kNever];
            SleepMs(200);
            CHECK_EQ([src resolveCount], 1, "a link far from expiry is kept");
        }

        g_context = "cancellation";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 300;
            BCStreamStore *store = MakeStore(src);
            uint64_t sz;
            CHECK([store sizeForSong:@"t:5" size:&sz isCancelled:kNever], "size");
            bcblock::Data other;
            std::thread waiter([&] { other = [store blockForSong:@"t:5" index:4 isCancelled:kNever]; });
            SleepMs(30);
            const double start = Now();
            const double deadline = start + 0.02;
            bcblock::Data got = [store blockForSong:@"t:5" index:4 isCancelled:^BOOL { return Now() > deadline; }];
            const double took = Now() - start;
            CHECK(got == nullptr, "cancelled caller gets nothing");
            CHECK(took < 0.1, "returns within 100 ms");
            waiter.join();
            CHECK(DataMatches(other, 4 * bcblock::kBlock), "the other caller still gets the block");
        }

        g_context = "size from the server";
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            uint64_t sz = 0;
            CHECK([store sizeForSong:@"t:6" size:&sz isCancelled:kNever], "size known");
            CHECK_EQ(sz, kFileSize, "the server's total");
            CHECK_EQ([src fetchCountForFirst:0], 1, "one request for the size");
        }

        g_context = "preload";
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/7", @"https://example.com/x", @"bandcamp://album/9"]];
            for (int i = 0; i < 100 && [src fetchCount] < 2; i++) SleepMs(20);
            SleepMs(150);
            CHECK_EQ([src fetchCount], 2, "block 0 and the tail");
            uint64_t sz = 0;
            CHECK([store sizeForSong:@"t:7" size:&sz isCancelled:kNever] && sz == kFileSize, "size without a download");
            CHECK(DataMatches([store blockForSong:@"t:7" index:0 isCancelled:kNever], 0), "block 0 from memory");
            const uint64_t tailFirst = kFileSize - bcblock::kTail;
            CHECK(DataMatches([store blockForSong:@"t:7" index:bcblock::kTailIndex isCancelled:kNever], tailFirst),
                  "tail from memory");
            SleepMs(100);
            CHECK_EQ([src fetchCount], 2 + 4, "only read-ahead after block 0, nothing for size or the tail");
        }
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 100;
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/11", @"bandcamp://track/12", @"bandcamp://track/13",
                                  @"bandcamp://track/14", @"bandcamp://track/15"]];
            [store preloadPaths:@[@"bandcamp://track/21", @"bandcamp://track/22", @"bandcamp://track/23"]];
            SleepMs(1200);
            std::set<std::string> songs = [src songsFetched];
            CHECK_EQ(songs.size(), 5, "2 running + 3 newer");
            CHECK(songs.count("t11") && songs.count("t12"), "running ones finish");
            CHECK(!songs.count("t13") && !songs.count("t14") && !songs.count("t15"), "waiting ones replaced");
            CHECK(songs.count("t21") && songs.count("t22") && songs.count("t23"), "newer ones run");
        }
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 10;
            BCStreamStore *store = MakeStore(src);
            NSMutableArray *paths = [NSMutableArray array];
            for (int i = 0; i < 40; i++) [paths addObject:[NSString stringWithFormat:@"bandcamp://track/%d", 100 + i]];
            [store preloadPaths:paths];
            int last = -1, stable = 0;
            for (int i = 0; i < 300 && stable < 10; i++) {
                SleepMs(20);
                int c = [src fetchCount];
                stable = (c == last) ? stable + 1 : 0;
                last = c;
            }
            CHECK_EQ([src songsFetched].size(), 30, "40 paths preload 30");
        }

        g_context = "network drops";
        {
            FakeSource *src = [FakeSource new];
            [src script:{{BCResultOffline, 0}, {BCResultOffline, 0}}];
            BCStreamStore *store = MakeStore(src);
            CHECK(DataMatches([store blockForSong:@"t:8" index:0 isCancelled:kNever], 0), "two drops are survived");
        }
        {
            FakeSource *src = [FakeSource new];
            [src script:{{BCResultOffline, 0}, {BCResultOffline, 0}, {BCResultOffline, 0}}];
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:8" index:0 isCancelled:kNever] == nullptr, "three drops fail");
            CHECK_EQ([src fetchCount], 3, "first try plus two retries");
        }

        g_context = "priority";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 200;
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:9" index:0 isCancelled:kNever] != nullptr, "block 0 (starts read-ahead)");
            const double start = Now();
            bcblock::Data d = [store blockForSong:@"t:9" index:8 isCancelled:kNever];
            const double took = Now() - start;
            CHECK(DataMatches(d, 8 * bcblock::kBlock), "the awaited block");
            CHECK(took < 0.35, "not queued behind read-ahead");
        }
    }
    TEST_MAIN_END();
}
