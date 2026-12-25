//
//  SystemCalendar.h
//  foo_jl_scrobble_mac
//
//  The user's calendar and time zone for the core
//

#pragma once

#import <Foundation/Foundation.h>

#include "CoreBridge.h"

class JL_HIDDEN ScrobbleSystemCalendar final : public jl::LocalCalendar {
public:
    jl::CivilTime local(jl::WallTime t) const override {
        NSDateComponents *c = [gregorian() components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                                      NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
                                             fromDate:ScrobbleDate(t)];
        return {{(int)c.year, (int)c.month, (int)c.day}, (int)c.hour, (int)c.minute, (int)c.second};
    }
    jl::WallTime startOfDay(jl::Date d) const override {
        NSDateComponents *c = [[NSDateComponents alloc] init];
        c.year = d.year;
        c.month = d.month;
        c.day = d.day;
        c.hour = 12;                                        // midnight may be missing or there twice
        NSCalendar *calendar = gregorian();
        return *ScrobbleWallTime([calendar startOfDayForDate:[calendar dateFromComponents:c]]);
    }
    std::string displayDate(jl::WallTime t) const override {
        return jl::str([NSDateFormatter localizedStringFromDate:ScrobbleDate(t)
                                                      dateStyle:NSDateFormatterMediumStyle
                                                      timeStyle:NSDateFormatterNoStyle]);
    }

private:
    // Days are the same in every calendar, their numbers aren't. Asked each time: the zone may change.
    static NSCalendar *gregorian() {
        NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = NSCalendar.currentCalendar.timeZone;
        return calendar;
    }
};
