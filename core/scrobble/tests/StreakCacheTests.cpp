//
//  StreakCacheTests.cpp
//  foo_jl_scrobble_mac
//
//  What the streak cache answers in each state. The rule for its age is in
//  StreakValidityTests.
//

#include "scrobble/StreakCache.h"

#include "common/tests/Check.h"

using namespace jl;
using namespace jl::scrobble;

static const WallTime kNow{std::chrono::seconds(1751000000)};
static const WallTime kMidnight{std::chrono::seconds(1750975200)};
static constexpr std::chrono::duration<double> kHour{3600};

static StreakCache complete() {
    StreakCache c;
    c.streakDays = 12;
    c.isDiscoveryComplete = true;
    c.calculatedAt = kNow;
    c.todayMidnight = kMidnight;
    c.timezoneName = "Europe/Prague";
    return c;
}

TEST(empty) {
    const StreakCache c;
    CHECK_EQ(c.streakDays, 0);
    CHECK_EQ(c.lastCheckedDay, 0);
    CHECK(!c.scrobbledToday && !c.isDiscoveryComplete && !c.discoveryInProgress);
    CHECK(!c.isValid(kHour, kNow, kMidnight, "Europe/Prague"));
    CHECK(c.needsMoreDiscovery());
}

TEST(discovery) {
    StreakCache c;
    c.discoveryInProgress = true;
    CHECK(!c.needsMoreDiscovery());
    c.discoveryInProgress = false;                  // interrupted
    CHECK(c.needsMoreDiscovery());
    c.isDiscoveryComplete = true;
    CHECK(!c.needsMoreDiscovery());
}

TEST(valid) {
    const StreakCache c = complete();
    CHECK(c.isValid(kHour, kNow, kMidnight, "Europe/Prague"));
    CHECK(c.isValid(kHour, kNow + std::chrono::hours(1), kMidnight, "Europe/Prague"));
    CHECK(!c.isValid(kHour, kNow + std::chrono::seconds(3601), kMidnight, "Europe/Prague"));
    CHECK(!c.isValid(kHour, kNow, kMidnight + std::chrono::hours(24), "Europe/Prague"));
    CHECK(!c.isValid(kHour, kNow, kMidnight, "Europe/London"));
}
