//
//  LocalMidnightTests.mm
//  foo_jl_scrobble_mac
//
//  Unit tests for ScrobbleLocalMidnight
//

#import <Foundation/Foundation.h>
#import "../src/Core/LocalMidnight.h"

#include "common/tests/Check.h"

TEST(start_of_the_local_day) {
    @autoreleasepool {
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSDate *someTime = [NSDate dateWithTimeIntervalSince1970:1751000000];
        NSDate *midnight = ScrobbleLocalMidnight(someTime, cal);
        NSDateComponents *c = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute |
                                               NSCalendarUnitSecond) fromDate:midnight];
        CHECK(c.hour == 0 && c.minute == 0 && c.second == 0);
        CHECK([midnight compare:someTime] != NSOrderedDescending);
        CHECK([ScrobbleLocalMidnight(midnight, cal) isEqualToDate:midnight]);
    }
}
