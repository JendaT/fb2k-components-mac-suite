#include "tidal/RateLimiter.h"
#include "common/tests/Check.h"

using namespace jl;
using jl::tidal::RateLimiter;
using std::chrono::seconds;

namespace { const WallTime start{std::chrono::days(20000)}; }

TEST(doublesToAMinute) {
    RateLimiter limiter;
    CHECK_EQ(limiter.currentDelay(start), 0.0);
    for (double expected : {1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 60.0, 60.0}) CHECK_EQ(limiter.recordRateLimitHit(start), expected);
    CHECK_EQ(limiter.currentDelay(start), 60.0);
}

TEST(waitRunsOut) {
    RateLimiter limiter;
    limiter.recordRateLimitHit(start);
    limiter.recordRateLimitHit(start);
    CHECK_EQ(limiter.currentDelay(start + std::chrono::milliseconds(500)), 1.5);
    CHECK_EQ(limiter.currentDelay(start + seconds(2)), 0.0);
    CHECK_EQ(limiter.currentDelay(start), 0.0);                      // over, even if the clock goes back
    CHECK_EQ(limiter.recordRateLimitHit(start + seconds(3)), 4.0);   // only a success resets the backoff
}

TEST(successResets) {
    RateLimiter limiter;
    limiter.recordRateLimitHit(start);
    limiter.recordRateLimitHit(start);
    limiter.recordSuccess();
    CHECK_EQ(limiter.currentDelay(start), 0.0);
    CHECK_EQ(limiter.recordRateLimitHit(start), 1.0);
}

TEST(clockSetBackProlongsTheWait) {
    RateLimiter limiter;
    limiter.recordRateLimitHit(start);
    CHECK_EQ(limiter.currentDelay(start - seconds(3600)), 3601.0);
}
