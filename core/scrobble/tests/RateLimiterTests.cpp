//
//  RateLimiterTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for the token bucket that limits scrobble batches, with
//  injected time.
//

#include "common/Collections.h"
#include "scrobble/LastFmConstants.h"

#include "common/tests/Check.h"

using namespace jl;

static WallTime at(double seconds) { return fromUnixSeconds(seconds); }
static double seconds(Millis wait) { return std::chrono::duration<double>(wait).count(); }

// Starts full; drains one token per acquire
TEST(burst_drain) {
    const double now = 1000.0;
    TokenBucket rl(1.0, 3, at(now));
    CHECK_NEAR(rl.tokens(at(now)), 3.0, 1e-9);  // starts at capacity
    CHECK(rl.tryTake(at(now)));  // 1st
    CHECK(rl.tryTake(at(now)));  // 2nd
    CHECK(rl.tryTake(at(now)));  // 3rd
    CHECK(!rl.tryTake(at(now)));  // 4th denied when empty
    CHECK_NEAR(rl.tokens(at(now)), 0.0, 1e-9);  // empty after burst
}

// Refill: elapsed * rate, clamped to capacity
TEST(refill) {
    double now = 1000.0;
    TokenBucket rl(2.0, 4, at(now));
    for (int i = 0; i < 4; i++) rl.tryTake(at(now));
    CHECK(!rl.tryTake(at(now)));  // empty

    now = 1000.25;  // 0.25s * 2/s = 0.5 tokens
    CHECK(!rl.tryTake(at(now)));  // half a token is not enough
    CHECK_NEAR(rl.tokens(at(now)), 0.5, 1e-9);  // partial refill visible

    now = 1000.5;   // total 1.0 token
    CHECK(rl.tryTake(at(now)));  // one full token acquired
    CHECK(!rl.tryTake(at(now)));  // and only one

    now = 2000.0;   // huge gap: clamps to capacity, not 1999 tokens
    CHECK_NEAR(rl.tokens(at(now)), 4.0, 1e-9);  // clamped to burst capacity
}

// Wait for the next token
TEST(waitTime) {
    double now = 1000.0;
    TokenBucket rl(0.5, 1, at(now));
    CHECK_NEAR(seconds(rl.waitFor(at(now))), 0.0, 1e-9);  // no wait when full
    CHECK(rl.tryTake(at(now)));  // drain
    CHECK_NEAR(seconds(rl.waitFor(at(now))), 2.0, 1e-9);  // 1 token at 0.5/s = 2s

    now = 1001.0;
    CHECK_NEAR(seconds(rl.waitFor(at(now))), 1.0, 1e-9);  // halfway there
    now = 1002.0;
    CHECK_NEAR(seconds(rl.waitFor(at(now))), 0.0, 1e-9);  // token ready
    CHECK(rl.tryTake(at(now)));  // acquire after wait
}

// Clock going backwards must not mint or destroy tokens
TEST(clock_backwards) {
    double now = 1000.0;
    TokenBucket rl(1.0, 2, at(now));
    rl.tryTake(at(now));
    now = 999.0;  // regression
    CHECK_NEAR(rl.tokens(at(now)), 1.0, 1e-9);  // no refill on negative elapsed
    CHECK(rl.tryTake(at(now)));  // remaining token still usable
}

// As the service makes it: 750 batches at once, then five a second
TEST(limits_of_the_service) {
    TokenBucket rl(scrobble::LastFm::kTokensPerSecond, scrobble::LastFm::kBurstCapacity, at(1000));
    int taken = 0;
    while (rl.tryTake(at(1000))) taken++;
    CHECK_EQ(taken, 750);
    CHECK(rl.waitFor(at(1000)) == Millis(200));
}
