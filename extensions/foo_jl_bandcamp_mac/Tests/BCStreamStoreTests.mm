// TEST_DEPS: src/Services/BCStreamStore.mm
#import <Foundation/Foundation.h>
#include <algorithm>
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
@property (atomic) double outageUntil;          // steady-clock seconds; ranges after block 0 fail until then
- (void)setFileSize:(uint64_t)size;
- (void)setPublicFileSize:(uint64_t)size;   // size of "w:" streams; 0 = same as the others
- (void)setPublic:(NSString *)songId on:(BOOL)on;   // while on, its key is "w:"; otherwise "t:"
- (std::vector<std::string>)resolvedKeys;
@property (atomic) BOOL limited;                 // links answer RateLimited
- (int)playbackResolves;
- (int)backgroundResolves;
- (std::vector<std::string>)songOrder;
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
    std::vector<std::string> _order;
    std::atomic<uint64_t> _size, _publicSize;
    std::set<std::string> _bought;   // songs whose key is public
    std::vector<std::string> _keys;
    int _playbackResolves, _backgroundResolves;
}

- (instancetype)init {
    if ((self = [super init])) { _linkLifetime = 4 * 3600; _size = kFileSize; }
    return self;
}
- (void)setFileSize:(uint64_t)size { _size = size; }
- (void)setPublicFileSize:(uint64_t)size { _publicSize = size; }
- (void)setPublic:(NSString *)songId on:(BOOL)on {
    std::lock_guard<std::mutex> l(_m);
    if (on) _bought.insert(songId.UTF8String); else _bought.erase(songId.UTF8String);
}
- (std::vector<std::string>)resolvedKeys { std::lock_guard<std::mutex> l(_m); return _keys; }
- (NSString *)streamKeyForSong:(NSString *)songId {
    if (![songId hasPrefix:@"t:"]) return @"";
    std::lock_guard<std::mutex> l(_m);
    if (!_bought.count(songId.UTF8String)) return songId;
    return [@"w:" stringByAppendingString:[songId substringFromIndex:2]];
}
- (std::vector<std::string>)songOrder { std::lock_guard<std::mutex> l(_m); return _order; }
- (void)script:(std::vector<Step>)steps { std::lock_guard<std::mutex> l(_m); _script = steps; }
- (int)resolveCount { std::lock_guard<std::mutex> l(_m); return _resolves; }
- (int)fetchCount { std::lock_guard<std::mutex> l(_m); return _fetches; }
- (int)fetchCountForFirst:(uint64_t)first { std::lock_guard<std::mutex> l(_m); return _byFirst[first]; }
- (std::vector<std::string>)urls { std::lock_guard<std::mutex> l(_m); return _urls; }
- (std::set<std::string>)songsFetched { std::lock_guard<std::mutex> l(_m); return _songs; }

- (int)playbackResolves { std::lock_guard<std::mutex> l(_m); return _playbackResolves; }
- (int)backgroundResolves { std::lock_guard<std::mutex> l(_m); return _backgroundResolves; }
- (BCResult)resolveLinkForSong:(NSString *)songId playback:(BOOL)playback url:(NSString **)url isCancelled:(BOOL (^)(void))cancelled {
    int n;
    { std::lock_guard<std::mutex> l(_m); n = ++_resolves; _keys.push_back(songId.UTF8String); (playback ? _playbackResolves : _backgroundResolves)++; }
    if (_limited) { *url = nil; return BCResultRateLimited; }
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
        std::string song = [[url substringWithRange:NSMakeRange(a.location + 3, b.location - a.location - 3)] UTF8String];
        if (_songs.insert(song).second) _order.push_back(song);
        if (!_script.empty()) { step = _script.front(); _script.erase(_script.begin()); scripted = true; }
    }
    for (int waited = 0; waited < _fetchDelayMs; waited += 10) {
        if (cancelled && cancelled()) return BCResultServerError;
        SleepMs(10);
    }
    if (scripted && !(step.result == BCResultOK && step.status == 206)) { *status = step.status; return step.result; }
    if (first > 0 && Now() < _outageUntil) return BCResultOffline;
    const bool isPublic = [url containsString:@"/s/w"];
    const uint64_t fileSize = (isPublic && _publicSize) ? _publicSize.load() : _size.load();
    if (first >= fileSize) { *status = 416; return BCResultServerError; }
    const uint64_t end = last < fileSize ? last : fileSize - 1;
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(end - first + 1)];
    uint8_t *p = (uint8_t *)d.mutableBytes;
    for (uint64_t i = first; i <= end; i++) p[i - first] = ByteAt(i);
    *data = d; *size = fileSize; *status = 206;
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

        g_context = "full cache of preloads";
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            for (int batch = 0; batch < 20; batch++) {
                NSMutableArray *paths = [NSMutableArray array];
                for (int i = 0; i < 30; i++) [paths addObject:[NSString stringWithFormat:@"bandcamp://track/%d", 1000 + batch * 30 + i]];
                [store preloadPaths:paths];
                int last = -1, stable = 0;
                for (int i = 0; i < 2000 && stable < 5; i++) {
                    SleepMs(10);
                    int c = [src fetchCount];
                    stable = (c == last) ? stable + 1 : 0;
                    last = c;
                }
            }
            CHECK_EQ([src songsFetched].size(), 600, "600 songs preloaded");
            const int before = [src fetchCount];
            const uint64_t blocks = (kFileSize + bcblock::kBlock - 1) / bcblock::kBlock;
            for (size_t i = 0; i < blocks; i++)
                CHECK([store blockForSong:@"t:9999" index:i isCancelled:kNever] != nullptr, "block read");
            SleepMs(300);
            const int used = [src fetchCount] - before;
            CHECK(used <= (int)blocks + 2, "one song is downloaded about once");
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
                                  @"bandcamp://track/14", @"bandcamp://track/15", @"bandcamp://track/16"]];
            [store preloadPaths:@[@"bandcamp://track/21", @"bandcamp://track/22", @"bandcamp://track/23"]];
            SleepMs(1200);
            std::set<std::string> songs = [src songsFetched];
            CHECK_EQ(songs.size(), 7, "4 running + 3 newer");
            CHECK(songs.count("t11") && songs.count("t12") && songs.count("t13") && songs.count("t14"), "running ones finish");
            CHECK(!songs.count("t15") && !songs.count("t16"), "waiting ones replaced");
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

        g_context = "a player joining a failing read-ahead keeps its retries";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 0;
            BCStreamStore *store = MakeStore(src);
            store.retryDelay = 0.1;
            const double start = Now();
            src.outageUntil = start + 0.35;
            CHECK([store blockForSong:@"t:30" index:0 isCancelled:kNever] != nullptr, "block 0");
            SleepMs(150);  // read-ahead of block 1 is in its retries; it gives up at about 0.2 s
            bcblock::Data d = [store blockForSong:@"t:30" index:1 isCancelled:kNever];
            CHECK(DataMatches(d, bcblock::kBlock), "the player's block arrives after the outage");
        }

        g_context = "size change";
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            uint64_t sz = 0;
            CHECK([store sizeForSong:@"t:31" size:&sz isCancelled:kNever] && sz == kFileSize, "old size");
            CHECK(DataMatches([store blockForSong:@"t:31" index:1 isCancelled:kNever], bcblock::kBlock), "old block 1");
            const uint64_t gen = [store generationForSong:@"t:31"];
            SleepMs(150);  // let the read-ahead of the old file finish
            CHECK_EQ([src fetchCountForFirst:bcblock::kBlock], 1, "block 1 fetched once so far");
            [src setFileSize:2000000];
            CHECK([store blockForSong:@"t:31" index:7 isCancelled:kNever] == nullptr, "the read fails");
            CHECK([store generationForSong:@"t:31"] != gen, "open files can see the change");
            SleepMs(100);
            CHECK([store sizeForSong:@"t:31" size:&sz isCancelled:kNever], "a fresh open works");
            CHECK_EQ(sz, 2000000, "with the new size");
            CHECK(DataMatches([store blockForSong:@"t:31" index:1 isCancelled:kNever], bcblock::kBlock), "new block 1");
            CHECK_EQ([src fetchCountForFirst:bcblock::kBlock], 2, "old blocks were dropped");
        }

        g_context = "small files";
        for (uint64_t small : {40000ull, 200000ull}) {
            FakeSource *src = [FakeSource new];
            [src setFileSize:small];
            BCStreamStore *store = MakeStore(src);
            uint64_t sz = 0;
            CHECK([store sizeForSong:@"t:32" size:&sz isCancelled:kNever] && sz == small, "size");
            CHECK(DataMatches([store blockForSong:@"t:32" index:0 isCancelled:kNever], 0), "block 0");
            bcblock::Data tail = [store blockForSong:@"t:32" index:bcblock::kTailIndex isCancelled:kNever];
            const uint64_t tailFirst = small > bcblock::kTail ? small - bcblock::kTail : 0;
            CHECK(DataMatches(tail, tailFirst), "tail");
            CHECK_EQ(tail ? tail->size() : 0, small - tailFirst, "tail length");
            SleepMs(50);
            CHECK_EQ([src fetchCount], 1, "one download for everything");
        }

        g_context = "next song goes first";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 100;
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/41", @"bandcamp://track/42", @"bandcamp://track/43",
                                  @"bandcamp://track/44", @"bandcamp://track/45", @"bandcamp://track/46",
                                  @"bandcamp://track/47", @"bandcamp://track/48", @"bandcamp://track/49"]];
            [store preloadNextPath:@"bandcamp://track/59"];
            [store preloadNextPath:@"https://example.com/x"];
            SleepMs(1500);
            std::vector<std::string> order = [src songOrder];
            CHECK_EQ(order.size(), 10, "the album's songs are kept");
            auto pos = [&](const char *s) { return std::find(order.begin(), order.end(), s) - order.begin(); };
            CHECK(pos("t59") <= 7, "the next song runs first of the waiting ones");
            CHECK(pos("t48") >= 8 && pos("t49") >= 8, "the others wait behind it");
        }

        g_context = "purchase and public streams are kept apart";
        {
            FakeSource *src = [FakeSource new];
            [src setPublicFileSize:1000000];
            [src setPublic:@"t:70" on:YES];
            BCStreamStore *store = MakeStore(src);
            NSString *wishKey = [store keyForSong:@"t:70"];
            CHECK([wishKey isEqualToString:@"w:70"], "an unbought song opens with a public key");
            uint64_t sz = 0;
            CHECK([store sizeForSong:wishKey size:&sz isCancelled:kNever] && sz == 1000000, "public size");
            [src setPublic:@"t:70" on:NO];
            NSString *buyKey = [store keyForSong:@"t:70"];
            CHECK([buyKey isEqualToString:@"t:70"], "after the purchase the next open gets the purchase key");
            CHECK([store sizeForSong:buyKey size:&sz isCancelled:kNever] && sz == kFileSize, "purchased size");
            CHECK(DataMatches([store blockForSong:wishKey index:1 isCancelled:kNever], bcblock::kBlock), "open song keeps its stream");
            CHECK(DataMatches([store blockForSong:buyKey index:2 isCancelled:kNever], 2 * bcblock::kBlock), "purchased stream");
            std::vector<std::string> keys = [src resolvedKeys];
            CHECK_EQ(keys.size(), 2, "one link per kind");
            CHECK(std::count(keys.begin(), keys.end(), "w:70") == 1 && std::count(keys.begin(), keys.end(), "t:70") == 1,
                  "each link asked with its own key");
            CHECK_EQ([store generationForSong:wishKey], 0, "no size clash between the kinds");
            CHECK([[store keyForSong:@"x:1"] length] == 0 && [[store keyForSong:@""] length] == 0, "bad id: no key");
        }
        {
            FakeSource *src = [FakeSource new];
            [src setPublic:@"t:80" on:YES];
            [src setPublic:@"t:82" on:YES];
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/80", @"bandcamp://track/81"]];
            for (int i = 0; i < 100 && [src fetchCount] < 4; i++) SleepMs(20);
            std::vector<std::string> keys = [src resolvedKeys];
            CHECK(std::count(keys.begin(), keys.end(), "w:80") == 1 && std::count(keys.begin(), keys.end(), "t:81") == 1,
                  "a preload picks the key per song");
            [store preloadNextPath:@"bandcamp://track/82"];
            for (int i = 0; i < 100 && [src songsFetched].size() < 3; i++) SleepMs(20);
            CHECK([src songsFetched].count("w82") == 1, "preloadNextPath picks the key too");
        }

        g_context = "playback and background";
        {
            FakeSource *src = [FakeSource new];
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:90" index:0 isCancelled:kNever] != nullptr, "a block");
            CHECK_EQ([src playbackResolves], 1, "a song being opened asks as playback");
            [store preloadPaths:@[@"bandcamp://track/91"]];
            for (int i = 0; i < 100 && [src backgroundResolves] < 1; i++) SleepMs(20);
            CHECK_EQ([src backgroundResolves], 1, "a preload asks as background");
            CHECK(![store rateLimitedRecently], "no refusal so far");
        }
        g_context = "rate limited";
        {
            FakeSource *src = [FakeSource new];
            src.limited = YES;
            BCStreamStore *store = MakeStore(src);
            CHECK([store blockForSong:@"t:92" index:0 isCancelled:kNever] == nullptr, "the open fails");
            CHECK_EQ([src resolveCount], 1, "no retries while Bandcamp is limiting");
            CHECK([store rateLimitedRecently], "the player can say why");
            std::vector<std::string> logged;
            [store preloadPaths:@[@"bandcamp://track/93", @"bandcamp://track/94"]];
            SleepMs(300);
            CHECK_EQ([src resolveCount], 3, "each preload asks once and is dropped");
            CHECK_EQ([src fetchCount], 0, "nothing downloaded");
            src.limited = NO;
            CHECK([store blockForSong:@"t:92" index:0 isCancelled:kNever] != nullptr, "works again afterwards");
        }
        {
            FakeSource *src = [FakeSource new];
            src.limited = YES;
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/95"]];
            SleepMs(200);
            CHECK(![store rateLimitedRecently], "a dropped preload is not a playback failure");
        }

        g_context = "shutdown";
        {
            FakeSource *src = [FakeSource new];
            src.fetchDelayMs = 300;
            BCStreamStore *store = MakeStore(src);
            [store preloadPaths:@[@"bandcamp://track/51", @"bandcamp://track/52", @"bandcamp://track/53",
                                  @"bandcamp://track/54"]];
            bcblock::Data waiting;
            std::thread waiter([&] { waiting = [store blockForSong:@"t:50" index:0 isCancelled:kNever]; });
            SleepMs(50);
            const double start = Now();
            [store shutdown];
            waiter.join();
            CHECK(Now() - start < 0.1, "waiting callers return at once");
            CHECK(waiting == nullptr, "with nothing");
            SleepMs(100);
            const int count = [src fetchCount];
            CHECK([store blockForSong:@"t:50" index:2 isCancelled:kNever] == nullptr, "no new block");
            [store preloadPaths:@[@"bandcamp://track/55"]];
            [store preloadNextPath:@"bandcamp://track/56"];
            SleepMs(700);
            CHECK_EQ([src fetchCount], count, "no download starts after shutdown");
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
