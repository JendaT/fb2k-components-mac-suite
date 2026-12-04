//
//  BCStreamStore.mm
//

#import "BCStreamStore.h"
#include "../Core/LinkCore.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <ctime>
#include <deque>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <thread>
#include <unordered_set>
#include <vector>

namespace {

constexpr size_t kCacheBytes = 128u * 1024 * 1024;
constexpr size_t kBackgroundSlots = 3;      // read-ahead downloads at once
constexpr size_t kMaxQueuedReadAhead = 16;
constexpr size_t kPreloadAtOnce = 4, kPreloadMax = 30;
constexpr int kRetries = 2;

struct SongState {
    std::mutex linkMutex;
    std::string url;
    long long expiry = 0;
    std::atomic<uint64_t> size{0};
    std::atomic<uint64_t> gen{0};   // bumped when the file changed on the server
};

enum class Mode { Demand, Preload, ReadAhead };

struct Flight {
    std::string song, key;
    size_t index = 0;
    enum State { Queued, Running, Done } state = Queued;
    bool background = false;     // nobody at the player is waiting for it
    bool startedBackground = false;
    bool holdsSlot = false;
    int waiters = 0;
    std::atomic<bool> abandoned{false};  // the last waiting player gave up
    std::atomic<bool> sawAbandon{false};
    bcblock::Data data;
    bool aborted = false;        // ended because it was abandoned
};

using FlightPtr = std::shared_ptr<Flight>;
using StatePtr = std::shared_ptr<SongState>;

std::string KeyFor(const std::string &song, size_t index) { return song + '\0' + std::to_string(index); }

bool IsAuthStatus(NSInteger s) { return s == 403 || s == 404 || s == 410; }

}  // namespace

@interface BCStreamStore ()
- (StatePtr)stateFor:(const std::string &)song;
- (void)startFlightLocked:(FlightPtr)f;
- (void)pumpLocked;
- (void)runFlight:(FlightPtr)f;
- (bcblock::Data)download:(StatePtr)st flight:(FlightPtr)f;
- (BCResult)linkFor:(StatePtr)st song:(NSString *)songId stale:(nullable NSString *)stale playback:(BOOL)playback
        isCancelled:(BOOL (^)(void))cancelled url:(NSString *_Nullable *_Nonnull)url;
- (bcblock::Data)waitBlock:(const std::string &)song index:(size_t)index mode:(Mode)mode
                 isCancelled:(nullable BOOL (^)(void))cancelled;
- (void)scheduleReadAheadFor:(const std::string &)song index:(size_t)index;
- (void)pumpPreloadLocked;
- (void)runPreloadJob:(std::string)song;
- (void)log:(NSString *)message;
- (void)invalidateSong:(const std::string &)song state:(StatePtr)st;
- (std::string)keyForPath:(NSString *)path;
@end

@implementation BCStreamStore {
    id<BCStreamSource> _source;
    std::unique_ptr<bcblock::Cache> _cache;
    std::mutex _m;                      // guards everything below
    std::condition_variable _cv;
    std::unordered_map<std::string, StatePtr> _songs;
    std::unordered_map<std::string, FlightPtr> _flights;
    std::deque<FlightPtr> _queue;       // read-ahead waiting for a slot, newest first
    size_t _bgRunning;
    std::deque<std::string> _pending;   // songs waiting to be preloaded
    size_t _preloadRunning;
    std::atomic<bool> _stopped;
    std::atomic<double> _limitedAt;     // steady-clock seconds of the last refusal that failed a waiting player
}

- (instancetype)initWithSource:(id<BCStreamSource>)source {
    if ((self = [super init])) {
        _source = source;
        _cache = std::make_unique<bcblock::Cache>(kCacheBytes);
        _retryDelay = 0.5;
        _bgRunning = 0;
        _preloadRunning = 0;
        _stopped = false;
        _limitedAt = -1e9;
    }
    return self;
}

- (void)log:(NSString *)message {
    void (^l)(NSString *) = self.logger;
    if (l) l(message);
}

- (StatePtr)stateFor:(const std::string &)song {
    std::lock_guard<std::mutex> lock(_m);
    StatePtr &p = _songs[song];
    if (!p) p = std::make_shared<SongState>();
    return p;
}

#pragma mark Scheduling

// Lock held.
// Real threads, not the shared dispatch pool: the pool can be full of blocked callers, and the
// player's downloads must still start.
- (void)startFlightLocked:(FlightPtr)f {
    if (_stopped) {
        f->state = Flight::Done;
        _flights.erase(f->key);
        _cv.notify_all();
        return;
    }
    f->state = Flight::Running;
    std::thread([self, f] { @autoreleasepool { [self runFlight:f]; } }).detach();
}

// Lock held. Read-ahead runs in a few slots of its own, so it never takes anything from the player.
- (void)pumpLocked {
    while (!_stopped && _bgRunning < kBackgroundSlots && !_queue.empty()) {
        FlightPtr f = _queue.front();
        _queue.pop_front();
        f->holdsSlot = true;
        _bgRunning++;
        [self startFlightLocked:f];
    }
}

- (void)runFlight:(FlightPtr)f {
    StatePtr st = [self stateFor:f->song];
    const uint64_t gen = st->gen;
    bcblock::Data d = [self download:st flight:f];
    if (d && st->gen != gen) d = nullptr;  // the file changed meanwhile: these bytes are from the old one
    if (d) {
        _cache->put(f->song, f->index, d);
        if (st->gen != gen) { _cache->removeSong(f->song); d = nullptr; }
    }
    std::lock_guard<std::mutex> lock(_m);
    f->data = d;
    f->aborted = !d && f->sawAbandon;
    f->state = Flight::Done;
    auto it = _flights.find(f->key);
    if (it != _flights.end() && it->second == f) _flights.erase(it);
    if (f->holdsSlot) { f->holdsSlot = false; _bgRunning--; }
    [self pumpLocked];
    _cv.notify_all();
}

#pragma mark Download

- (BCResult)linkFor:(StatePtr)st song:(NSString *)songId stale:(NSString *)stale playback:(BOOL)playback
        isCancelled:(BOOL (^)(void))cancelled url:(NSString **)url {
    std::lock_guard<std::mutex> lock(st->linkMutex);
    const bool need = st->url.empty() ||
                      bclink::linkNeedsRenewal(st->expiry, (long long)time(NULL)) ||
                      (stale && st->url == stale.UTF8String);
    if (need) {
        NSString *fresh = nil;
        BCResult r = [_source resolveLinkForSong:songId playback:playback url:&fresh isCancelled:cancelled];
        if (r != BCResultOK) return r;
        if (fresh.length == 0) return BCResultServerError;
        st->url = fresh.UTF8String;
        st->expiry = bclink::linkExpiry(st->url);
    }
    *url = [NSString stringWithUTF8String:st->url.c_str()];
    return BCResultOK;
}

- (bcblock::Data)download:(StatePtr)st flight:(FlightPtr)f {
    NSString *songId = [NSString stringWithUTF8String:f->song.c_str()];
    BOOL (^cancelled)(void) = ^BOOL {
        if (f->abandoned || _stopped) { f->sawAbandon = true; return YES; }
        return NO;
    };
    const uint64_t knownSize = st->size;
    const bool learnSize = knownSize == 0;
    bcblock::Range range = (f->index == 0 && learnSize) ? bcblock::Range{0, bcblock::kBlock - 1}
                                                       : bcblock::blockRange(f->index, knownSize);
    if (range.first > range.last) return nullptr;

    int failures = 0;
    bool renewed = false;
    bool loginRetried = false;
    NSString *used = nil, *staleLink = nil;
    NSInteger status = 0;
    for (;;) {
        if (cancelled()) return nullptr;
        NSString *url = nil;
        status = 0;
        BCResult res = [self linkFor:st song:songId stale:staleLink playback:!f->background isCancelled:cancelled url:&url];
        staleLink = nil;
        if (res == BCResultOK) {
            NSData *bytes = nil;
            uint64_t total = 0;
            used = url;
            res = [_source fetchURL:url first:range.first last:range.last data:&bytes totalSize:&total
                        httpStatus:&status isCancelled:cancelled];
            if (res == BCResultOK && total > 0) {
                // The size is stored once. A different answer later means the file changed: fail,
                // drop the song's blocks and size, and let open files see it.
                uint64_t zero = 0;
                st->size.compare_exchange_strong(zero, total);
                if (st->size != total) {
                    [self invalidateSong:f->song state:st];
                    [self log:@"Bandcamp: a song changed on the server; reopen it"];
                    return nullptr;
                }
            }
            if (res == BCResultOK) {
                const uint64_t want = range.last - range.first + 1;
                const bool sizeOK = learnSize ? (total > 0 && bytes.length == std::min<uint64_t>(bcblock::kBlock, total))
                                              : bytes.length == want;
                if (sizeOK) {
                    auto vec = std::make_shared<std::vector<uint8_t>>((const uint8_t *)bytes.bytes,
                                                                      (const uint8_t *)bytes.bytes + bytes.length);
                    return vec;
                }
                res = BCResultServerError;  // an answer of the wrong length is a failed fetch
            }
        }
        if (cancelled()) return nullptr;

        if (IsAuthStatus(status)) {
            if (renewed) break;           // the second refusal in a row is final
            renewed = true;
            staleLink = used;
            continue;
        }
        if (res == BCResultBadLogin && !loginRetried) {   // one HTTP 500 is not yet a wrong login
            loginRetried = true;
            continue;
        }
        if (res == BCResultBadLogin || res == BCResultUnsupported) break;
        if (res == BCResultRateLimited) {   // the gate decided; trying again now would only make it longer
            if (!f->background) {
                _limitedAt = std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
                [self log:@"Bandcamp is limiting requests, try again in a minute"];
            }
            return nullptr;
        }
        if (failures++ >= kRetries) break;
        const NSTimeInterval delay = self.retryDelay;
        const auto until = std::chrono::steady_clock::now() + std::chrono::duration<double>(delay);
        while (std::chrono::steady_clock::now() < until) {
            if (cancelled()) return nullptr;
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
    }
    [self log:[NSString stringWithFormat:@"Bandcamp: a part of a song could not be loaded (%@)",
               status > 0 ? [NSString stringWithFormat:@"HTTP %ld", (long)status] : @"no answer"]];
    return nullptr;
}

- (void)invalidateSong:(const std::string &)song state:(StatePtr)st {
    st->gen++;
    st->size = 0;
    _cache->removeSong(song);
}

- (uint64_t)generationForSong:(NSString *)songId {
    if (songId.length == 0) return 0;
    return [self stateFor:songId.UTF8String]->gen;
}

#pragma mark Blocks

- (bcblock::Data)waitBlock:(const std::string &)song index:(size_t)index mode:(Mode)mode
                 isCancelled:(BOOL (^)(void))cancelled {
    StatePtr st = [self stateFor:song];
    for (int attempt = 0; attempt < 4; attempt++) {
        if (_stopped || (cancelled && cancelled())) return nullptr;

        if (index != 0 && st->size == 0) {  // the size comes with the first block
            if (![self waitBlock:song index:0 mode:mode isCancelled:cancelled]) return nullptr;
            if (st->size == 0) return nullptr;
        }
        if (index == bcblock::kTailIndex && st->size <= bcblock::kBlock) {
            // A small file's tail is the end of its first block: no second download.
            if (bcblock::Data cached = _cache->get(song, index)) return cached;
            bcblock::Data first = [self waitBlock:song index:0 mode:mode isCancelled:cancelled];
            if (!first) return nullptr;
            const size_t n = std::min<size_t>(first->size(), bcblock::kTail);
            auto tail = std::make_shared<std::vector<uint8_t>>(first->end() - n, first->end());
            _cache->put(song, index, tail);
            return tail;
        }

        FlightPtr f;
        bool gaveUp = false;
        {
            std::unique_lock<std::mutex> lock(_m);
            if (_stopped) return nullptr;
            const std::string key = KeyFor(song, index);
            auto it = _flights.find(key);
            if (it == _flights.end()) {
                if (bcblock::Data cached = _cache->get(song, index)) {
                    lock.unlock();
                    if (mode == Mode::Demand) [self scheduleReadAheadFor:song index:index];
                    return cached;
                }
                f = std::make_shared<Flight>();
                f->song = song; f->key = key; f->index = index;
                f->background = f->startedBackground = mode != Mode::Demand;
                _flights[key] = f;
                [self startFlightLocked:f];
            } else {
                f = it->second;
                if (mode == Mode::Demand) { f->background = false; f->abandoned = false; }
                if (f->state == Flight::Queued) {  // promoted: the player is waiting for it now
                    auto q = std::find(_queue.begin(), _queue.end(), f);
                    if (q != _queue.end()) _queue.erase(q);
                    [self startFlightLocked:f];
                }
            }
            if (mode == Mode::Demand) f->waiters++;
            while (f->state != Flight::Done) {
                if (_stopped || (cancelled && cancelled())) { gaveUp = true; break; }
                _cv.wait_for(lock, std::chrono::milliseconds(50));
            }
            if (mode == Mode::Demand) {
                f->waiters--;
                if (gaveUp && f->waiters == 0 && !f->background) f->abandoned = true;
            }
        }
        if (gaveUp) return nullptr;
        if (f->data) {
            if (mode == Mode::Demand) [self scheduleReadAheadFor:song index:index];
            return f->data;
        }
        // Abandoned by someone else while we were waiting, or a background download that failed
        // before the player joined it (it had only its remaining tries): start again with full retries.
        if (!f->aborted && !(mode == Mode::Demand && f->startedBackground)) return nullptr;
    }
    return nullptr;
}

- (void)scheduleReadAheadFor:(const std::string &)song index:(size_t)index {
    if (index == bcblock::kTailIndex) return;
    StatePtr st = [self stateFor:song];
    const uint64_t size = st->size;
    if (size == 0 || _stopped) return;
    std::vector<size_t> want = bcblock::wanted((uint64_t)index * bcblock::kBlock, size);
    std::vector<FlightPtr> fresh;
    std::lock_guard<std::mutex> lock(_m);
    if (_stopped) return;
    for (size_t i : want) {
        if (i == index) continue;
        const std::string key = KeyFor(song, i);
        if (_flights.count(key) || _cache->get(song, i)) continue;
        FlightPtr f = std::make_shared<Flight>();
        f->song = song; f->key = key; f->index = i; f->background = f->startedBackground = true;
        _flights[key] = f;
        fresh.push_back(f);
    }
    // Newest request first, its nearest block first: after a seek the old read-ahead is stale.
    for (auto it = fresh.rbegin(); it != fresh.rend(); ++it) _queue.push_front(*it);
    while (_queue.size() > kMaxQueuedReadAhead) {
        FlightPtr drop = _queue.back();
        _queue.pop_back();
        _flights.erase(drop->key);
        drop->state = Flight::Done;
    }
    [self pumpLocked];
}

- (BOOL)sizeForSong:(NSString *)songId size:(uint64_t *)size isCancelled:(BOOL (^)(void))cancelled {
    if (songId.length == 0) return NO;
    const std::string song = songId.UTF8String;
    StatePtr st = [self stateFor:song];
    if (st->size == 0) {
        if (![self waitBlock:song index:0 mode:Mode::Demand isCancelled:cancelled]) return NO;
    }
    const uint64_t s = st->size;
    if (s == 0) return NO;
    *size = s;
    return YES;
}

- (bcblock::Data)blockForSong:(NSString *)songId index:(size_t)index isCancelled:(BOOL (^)(void))cancelled {
    if (songId.length == 0) return nullptr;
    return [self waitBlock:songId.UTF8String index:index mode:Mode::Demand isCancelled:cancelled];
}

#pragma mark Preload

- (NSString *)keyForSong:(NSString *)songId {
    if (![songId isKindOfClass:NSString.class] || songId.length == 0 || [self isShutDown]) return @"";
    NSString *key = [_source streamKeyForSong:songId];
    return key ?: @"";
}

// The stream key for a bandcamp://track/ path; "" for any other path. Called without the lock held.
- (std::string)keyForPath:(NSString *)path {
    const std::string id = bclink::songIdFromPath(path.UTF8String ?: "");
    if (id.empty()) return "";
    NSString *key = [self keyForSong:[NSString stringWithUTF8String:id.c_str()]];
    return key.length ? std::string(key.UTF8String) : std::string();
}

- (void)preloadPaths:(NSArray<NSString *> *)paths {
    std::vector<std::string> songs;
    std::unordered_set<std::string> seen;
    for (id p in paths) {
        if (![p isKindOfClass:NSString.class]) continue;
        const std::string id = [self keyForPath:(NSString *)p];
        if (id.empty() || !seen.insert(id).second) continue;
        songs.push_back(id);
        if (songs.size() == kPreloadMax) break;
    }
    if (songs.empty()) return;
    std::lock_guard<std::mutex> lock(_m);
    if (_stopped) return;
    _pending.assign(songs.begin(), songs.end());
    [self pumpPreloadLocked];
}

- (void)preloadNextPath:(NSString *)path {
    if (![path isKindOfClass:NSString.class]) return;
    const std::string song = [self keyForPath:path];
    if (song.empty()) return;
    std::lock_guard<std::mutex> lock(_m);
    if (_stopped) return;
    _pending.erase(std::remove(_pending.begin(), _pending.end(), song), _pending.end());
    _pending.push_front(song);
    [self pumpPreloadLocked];
}

- (BOOL)isShutDown { return _stopped; }

- (BOOL)rateLimitedRecently {
    const double now = std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
    return now - _limitedAt < 30;
}

- (void)shutdown {
    _stopped = true;
    self.logger = nil;
    std::lock_guard<std::mutex> lock(_m);
    for (const FlightPtr &f : _queue) {
        f->state = Flight::Done;
        _flights.erase(f->key);
    }
    _queue.clear();
    _pending.clear();
    for (auto &kv : _flights) kv.second->abandoned = true;  // running downloads stop at their next poll
    _cv.notify_all();
}

// Lock held.
- (void)pumpPreloadLocked {
    while (!_stopped && _preloadRunning < kPreloadAtOnce && !_pending.empty()) {
        std::string song = _pending.front();
        _pending.pop_front();
        _preloadRunning++;
        std::thread([self, song] { @autoreleasepool { [self runPreloadJob:song]; } }).detach();
    }
}

- (void)runPreloadJob:(std::string)song {
    StatePtr st = [self stateFor:song];
    if ([self waitBlock:song index:0 mode:Mode::Preload isCancelled:nil] && st->size > 0)
        [self waitBlock:song index:bcblock::kTailIndex mode:Mode::Preload isCancelled:nil];
    std::lock_guard<std::mutex> lock(_m);
    _preloadRunning--;
    [self pumpPreloadLocked];
}

@end
