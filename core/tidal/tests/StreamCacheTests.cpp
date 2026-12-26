// Hit, miss, expiry, removal and clearing of the stream cache, and its keys by quality.
#include "tidal/StreamCache.h"
#include "common/tests/Check.h"
#include <thread>

using namespace jl;
using namespace jl::tidal;

namespace {

constexpr Quality kQ = Quality::Lossless;
const WallTime now = fromUnixSeconds(1778307200);

Shared<PlaybackInfo> info(const std::string& id) { return std::make_shared<const PlaybackInfo>(PlaybackInfo{.trackId = id}); }

}

TEST(setGetRemove) {
    StreamCache cache;
    CHECK(!cache.get("t1", kQ, now));
    const auto stored = info("t1");
    cache.set("t1", kQ, stored, now);
    CHECK(cache.get("t1", kQ, now) == stored);
    CHECK_EQ(cache.size(), 1u);
    cache.removeTrack("t1");
    CHECK(!cache.get("t1", kQ, now));
    cache.set("", kQ, stored, now);
    CHECK(!cache.get("", kQ, now));
    cache.set("t1", kQ, nullptr, now);
    CHECK_EQ(cache.size(), 0u);
}

// The same track pinned to two qualities resolves to two different CDN URLs.
TEST(qualities) {
    StreamCache cache;
    const auto lossless = info("t2"), high = info("t2");
    cache.set("t2", Quality::Lossless, lossless, now);
    cache.set("t2", Quality::High, high, now);
    CHECK_EQ(cache.size(), 2u);
    CHECK(cache.get("t2", Quality::Lossless, now) == lossless);
    CHECK(cache.get("t2", Quality::High, now) == high);
    CHECK(!cache.get("t2", Quality::Low, now));

    // A stale stream URL invalidates the track whichever pin asked for it.
    cache.removeTrack("t2");
    CHECK(!cache.get("t2", Quality::Lossless, now));
    CHECK(!cache.get("t2", Quality::High, now));

    cache.set("t2", kQ, lossless, now);
    cache.set("t22", kQ, high, now);
    cache.removeTrack("t2");
    CHECK(cache.get("t22", kQ, now) == high);
}

TEST(expiry) {
    StreamCache cache;
    cache.setWithTtl("expired", kQ, info("expired"), now, -1);
    CHECK(!cache.get("expired", kQ, now));
    CHECK_EQ(cache.size(), 0u);

    cache.setWithTtl("alive", kQ, info("alive"), now, 60);
    cache.setWithTtl("dead", kQ, info("dead"), now, -1);
    cache.purgeExpired(now);
    CHECK_EQ(cache.size(), 1u);
    CHECK(cache.get("alive", kQ, now) != nullptr);

    const auto ttl = std::chrono::seconds(static_cast<std::int64_t>(kStreamCacheTtl));
    cache.set("t", kQ, info("t"), now);
    CHECK(cache.get("t", kQ, now + ttl - std::chrono::microseconds(1)) != nullptr);
    CHECK(!cache.get("t", kQ, now + ttl));
    // Storing drops what has expired meanwhile.
    cache.set("other", kQ, info("other"), now + std::chrono::hours(24));
    CHECK_EQ(cache.size(), 1u);
}

// A resolve that started before a clear (a sign-in) must not put its answer back afterwards.
TEST(epochAfterClear) {
    StreamCache cache;
    const std::uint64_t before = cache.currentEpoch();
    cache.clear();
    CHECK(cache.currentEpoch() != before);
    cache.set("t9", kQ, info("t9"), now, before);
    CHECK(!cache.get("t9", kQ, now));
    const auto fresh = info("t9"), plain = info("t10");
    cache.set("t9", kQ, fresh, now, cache.currentEpoch());
    CHECK(cache.get("t9", kQ, now) == fresh);
    cache.set("t10", kQ, plain, now);
    CHECK(cache.get("t10", kQ, now) == plain);
}

TEST(clearAndShutdown) {
    StreamCache cache;
    cache.set("a", kQ, info("a"), now);
    cache.set("b", kQ, info("b"), now);
    cache.clear();
    CHECK_EQ(cache.size(), 0u);
    cache.set("c", kQ, info("c"), now);
    cache.shutdown();
    CHECK(!cache.get("c", kQ, now));
    cache.set("d", kQ, info("d"), now);
    CHECK_EQ(cache.size(), 0u);
}

TEST(threads) {
    StreamCache cache;
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; ++t) {
        threads.emplace_back([&cache, t] {
            for (int i = 0; i < 500; ++i) {
                const std::string id = std::to_string(i % 20);
                cache.set(id, kQ, info(id), now, cache.currentEpoch());
                const auto found = cache.get(id, kQ, now);
                CHECK(!found || found->trackId == id);
                if (i % 50 == t) cache.clear();
                if (i % 7 == t) cache.removeTrack(id);
            }
        });
    }
    for (std::thread& thread : threads) thread.join();
    CHECK(cache.size() <= 20);
}
