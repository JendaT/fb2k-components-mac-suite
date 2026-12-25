//
//  StreakCacheFacadeTests.mm
//  foo_jl_scrobble_mac
//
//  What ends the cached streak: its age, an invalidation and another local
//  midnight, but not the name of the time zone.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleStreakCache.h"

#include "common/tests/Check.h"

// The system's zone, not defaultTimeZone, which localTimeZone doesn't follow
static void setZone(const char *name) {
    setenv("TZ", name, 1);
    [NSTimeZone resetSystemTimeZone];
}

static ScrobbleStreakCache *finishedCache() {
    ScrobbleStreakCache *cache = [[ScrobbleStreakCache alloc] init];
    [cache finishWithStreakDays:12 scrobbledToday:YES complete:YES calculatedAt:[NSDate date]];
    return cache;
}

TEST(age_and_invalidation) {
    @autoreleasepool {
        CHECK(![[[ScrobbleStreakCache alloc] init] isValidForDuration:3600]);

        ScrobbleStreakCache *cache = finishedCache();
        CHECK_EQ(cache.streakDays, 12);
        CHECK([cache isValidForDuration:3600]);
        CHECK(![cache isValidForDuration:-1]);
        [cache invalidate];
        CHECK_EQ(cache.streakDays, 0);
        CHECK(![cache isValidForDuration:3600]);
    }
}

// A defect of the releases, kept: they compared the zone with itself
TEST(time_zone_change) {
    @autoreleasepool {
        setZone("Europe/Prague");
        ScrobbleStreakCache *cache = finishedCache();
        CHECK([cache isValidForDuration:3600]);
        setZone("Europe/Berlin");                       // the same midnight
        CHECK([NSTimeZone.localTimeZone.name isEqualToString:@"Europe/Berlin"]);
        CHECK([cache isValidForDuration:3600]);
        setZone("Asia/Tokyo");                          // another midnight
        CHECK(![cache isValidForDuration:3600]);
    }
}
