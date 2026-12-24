//
//  StreakValidityTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for the StreakValidity predicate: age, rollover, timezone.
//

#include "../src/Core/StreakValidity.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;
using namespace std::chrono_literals;

TEST(streak_validity) {
    const WallTime now = fromUnixSeconds(1751000000);
    const WallTime calc = now - 100s;
    const WallTime midnight = now - 40000s;
    const std::string prague = "Europe/Prague";

    CHECK(StreakCacheIsValid(calc, now, 3600s, midnight, midnight, prague, prague));  // fresh cache is valid
    CHECK(!StreakCacheIsValid(std::nullopt, now, 3600s, midnight, midnight, prague, prague));  // never calculated
    CHECK(!StreakCacheIsValid(now - 3700s, now, 3600s, midnight, midnight, prague, prague));  // older than cache duration
    CHECK(!StreakCacheIsValid(calc, now, 3600s, midnight, midnight + 24h, prague, prague));  // day rollover invalidates
    CHECK(!StreakCacheIsValid(calc, now, 3600s, std::nullopt, midnight, prague, prague));  // missing stored midnight
    CHECK(!StreakCacheIsValid(calc, now, 3600s, midnight, midnight, prague, "America/New_York"));  // timezone change
    CHECK(!StreakCacheIsValid(calc, now, 3600s, midnight, midnight, std::nullopt, prague));  // missing stored timezone
}

TEST(streak_validity_limits) {
    const WallTime now = fromUnixSeconds(1751000000);
    CHECK(StreakCacheIsValid(now - 3600s, now, 3600s, now, now, "", ""));  // exactly as old as allowed
    CHECK(!StreakCacheIsValid(now - 3600s - 1us, now, 3600s, now, now, "", ""));
    CHECK(StreakCacheIsValid(now + 1h, now, 0s, now, now, "", ""));  // the clock was set back
    CHECK(StreakCacheIsValid(now - 1h, now, std::chrono::duration<double>(9e18), now, now, "", ""));
}
