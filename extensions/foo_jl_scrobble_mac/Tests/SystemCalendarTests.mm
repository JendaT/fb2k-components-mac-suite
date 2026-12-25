//
//  SystemCalendarTests.mm
//  foo_jl_scrobble_mac
//
//  The days of a streak are those that NSCalendar gives, also where the
//  clocks change
//

#import "../src/Core/SystemCalendar.h"

#include <random>

#include "common/tests/Check.h"
#include "scrobble/StreakDiscovery.h"

TEST(days_as_nscalendar_has_them) {
    std::mt19937 random(7);
    // The clocks change at night, at midnight and by half an hour. A day that a country left out counts as one here, and not for NSCalendar.
    for (const char *zone : {"GMT", "Europe/Prague", "America/New_York", "America/Santiago", "Australia/Lord_Howe", "Asia/Kathmandu"}) {
        setenv("TZ", zone, 1);
        [NSTimeZone resetSystemTimeZone];
        const ScrobbleSystemCalendar calendar;
        NSCalendar *mac = [NSCalendar currentCalendar];
        CHECK([mac.timeZone.name isEqualToString:@(zone)]);
        int different = 0;
        for (int i = 0; i < 4000; ++i) {
            @autoreleasepool {
                NSDate *t = [NSDate dateWithTimeIntervalSince1970:1300000000 + random() % 500000000];
                const NSInteger days = (NSInteger)(random() % 40) - 38;
                NSDate *there = [mac dateByAddingUnit:NSCalendarUnitDay value:days toDate:t options:0];
                const jl::WallTime shifted = jl::scrobble::shiftDays(calendar, *ScrobbleWallTime(t), days);
                NSDate *start = [mac startOfDayForDate:there];
                const jl::WallTime coreStart = calendar.startOfDay(calendar.local(shifted).date);
                NSDate *end = [mac dateByAddingUnit:NSCalendarUnitDay value:1 toDate:start options:0];
                const jl::WallTime coreEnd = jl::scrobble::shiftDays(calendar, coreStart, 1);
                if (shifted != *ScrobbleWallTime(there) || coreStart != *ScrobbleWallTime(start) || coreEnd != *ScrobbleWallTime(end)) {
                    if (++different <= 3)
                        NSLog(@"%s: %@ %+ld days: %@ / %@, start %@ / %@, end %@ / %@", zone, t, (long)days, ScrobbleDate(shifted), there,
                              ScrobbleDate(coreStart), start, ScrobbleDate(coreEnd), end);
                }
            }
        }
        CHECK_EQ(different, 0);
    }
}
