#include "cloud_streamer/StreamCache.h"
#include "cloud_streamer/tests/CacheTestSupport.h"

using namespace jl::cloud_streamer;
using std::chrono::seconds;

struct Setup {
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    StreamCache cache{clock, log};
    int64_t left(CloudService service, const std::string& link) {
        cache.set("k", link, service, 7);
        const auto entry = cache.get("k");
        return entry ? entry->timeRemaining(clock->continuous()) : -1;
    }
    std::string expiring(int in) const {
        return "l?expire=" + std::to_string(static_cast<int64_t>(jl::unixSeconds(clock->wall())) + in);
    }
};

TEST(streamCacheTimes) {
    Setup s;
    CHECK_EQ(s.left(CloudService::Mixcloud, "l"), 14400);
    CHECK_EQ(s.left(CloudService::SoundCloud, "l"), 7200);
    CHECK_EQ(s.left(CloudService::Unknown, "l"), 3600);
    CHECK_EQ(s.left(CloudService::YouTube, "l"), 3600);
    CHECK_EQ(s.left(CloudService::YouTube, s.expiring(1000)), 700);
    CHECK_EQ(s.left(CloudService::YouTube, s.expiring(100)), -1);
    CHECK_EQ(s.cache.size(), 0);                                   // reading an expired one removed it
    CHECK_EQ(s.left(CloudService::Mixcloud, "l"), 14400);
    CHECK_EQ(s.cache.get("k")->streamURL, "l");
    CHECK_EQ(s.cache.get("k")->service, CloudService::Mixcloud);
    CHECK_EQ(s.cache.get("k")->availableAt, 7.0);
    s.cache.set("k2", "", CloudService::Mixcloud);
    s.cache.set("", "l", CloudService::Mixcloud);
    CHECK_EQ(s.cache.size(), 1);
    s.cache.shutdown();
    CHECK(!s.cache.get("k").has_value());
}

TEST(expiry) {
    Setup s;
    s.cache.setWithTTL("a", "la", CloudService::SoundCloud, 10);
    s.cache.setWithTTL("b", "lb", CloudService::SoundCloud, 20);
    s.clock->sleep(seconds(9));                                    // a sleeping computer counts
    CHECK_EQ(s.cache.get("a")->timeRemaining(s.clock->continuous()), 1);
    CHECK_EQ(s.cache.expiredCount(), 0);
    s.clock->advance(seconds(1));
    CHECK_EQ(s.cache.expiredCount(), 1);
    CHECK_EQ(s.cache.size(), 2);
    s.cache.purgeExpired();
    CHECK_EQ(s.cache.size(), 1);
    CHECK(s.log->has("StreamCache purged 1 expired entries"));
    CHECK(!s.cache.get("a").has_value() && s.cache.get("b").has_value());
    // A user who sets the clock changes nothing.
    s.clock->setWall(s.clock->wall() + std::chrono::days(1));
    CHECK(s.cache.get("b").has_value());
}

TEST(removing) {
    Setup s;
    s.cache.set("a", "la", CloudService::SoundCloud);
    s.cache.set("b", "lb", CloudService::SoundCloud);
    CHECK(s.log->has("StreamCache set: a (TTL: 7200s)"));
    s.cache.remove("a");
    CHECK(!s.cache.get("a").has_value() && s.cache.get("b").has_value());
    s.cache.clear();
    CHECK_EQ(s.cache.size(), 0);
    s.cache.set("bad \xff", "l", CloudService::SoundCloud);
    s.cache.set("k", "bad \xff", CloudService::SoundCloud);
    CHECK_EQ(s.cache.size(), 0);
    CHECK(!s.cache.get("bad \xff").has_value());
}
