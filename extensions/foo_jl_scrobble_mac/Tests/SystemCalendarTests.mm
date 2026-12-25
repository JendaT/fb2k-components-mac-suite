//
//  SystemCalendarTests.mm
//  foo_jl_scrobble_mac
//
//  The days of a streak are those that NSCalendar gives, also where the
//  clocks change
//

#import "../src/Core/CoreBridge.h"

#include <random>

#include "common/tests/Check.h"
#include "scrobble/StreakDiscovery.h"

TEST(days_as_nscalendar_has_them) {
    std::mt19937 random(7);
    // The clocks change at night, at midnight and by half an hour. A day that a country left out counts as one here, and not for NSCalendar.
    for (const char *zone : {"GMT", "Europe/Prague", "America/New_York", "America/Santiago", "Australia/Lord_Howe", "Asia/Kathmandu"}) {
        setenv("TZ", zone, 1);
        [NSTimeZone resetSystemTimeZone];
        const auto shared = jl::makeCalendar();
        const jl::LocalCalendar &calendar = *shared;
        NSCalendar *mac = [NSCalendar currentCalendar];
        CHECK([mac.timeZone.name isEqualToString:@(zone)]);
        int different = 0;
        for (int i = 0; i < 4000; ++i) {
            @autoreleasepool {
                NSDate *t = [NSDate dateWithTimeIntervalSince1970:1300000000 + random() % 500000000];
                const NSInteger days = (NSInteger)(random() % 40) - 38;
                NSDate *there = [mac dateByAddingUnit:NSCalendarUnitDay value:days toDate:t options:0];
                const jl::WallTime shifted = jl::scrobble::shiftDays(calendar, *jl::wallTime(t), days);
                NSDate *start = [mac startOfDayForDate:there];
                const jl::WallTime coreStart = calendar.startOfDay(calendar.local(shifted).date);
                NSDate *end = [mac dateByAddingUnit:NSCalendarUnitDay value:1 toDate:start options:0];
                const jl::WallTime coreEnd = jl::scrobble::shiftDays(calendar, coreStart, 1);
                if (shifted != *jl::wallTime(there) || coreStart != *jl::wallTime(start) || coreEnd != *jl::wallTime(end)) {
                    if (++different <= 3)
                        NSLog(@"%s: %@ %+ld days: %@ / %@, start %@ / %@, end %@ / %@", zone, t, (long)days, jl::nsOrNil(shifted), there,
                              jl::nsOrNil(coreStart), start, jl::nsOrNil(coreEnd), end);
                }
            }
        }
        CHECK_EQ(different, 0);
    }
}

TEST(midnight_today) {
    @autoreleasepool {
        NSDate *before = [NSCalendar.currentCalendar startOfDayForDate:[NSDate date]];
        NSDate *midnight = ScrobbleLocalMidnight();
        NSDate *after = [NSCalendar.currentCalendar startOfDayForDate:[NSDate date]];
        CHECK([midnight isEqualToDate:before] || [midnight isEqualToDate:after]);
    }
}
