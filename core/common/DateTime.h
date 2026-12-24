#pragma once
#include "common/Base.h"
#include <chrono>
JL_BEGIN
using WallTime = std::chrono::sys_time<std::chrono::microseconds>;
using MonoTime = std::chrono::duration<std::int64_t, std::nano>;   // since an arbitrary start; compare only within one clock
using Millis = std::chrono::milliseconds;
struct Date { int year = 0, month = 0, day = 0; auto operator<=>(const Date&) const = default; };
struct CivilTime { Date date; int hour = 0, minute = 0, second = 0; };
CivilTime utcCivil(WallTime t);                                    // replaces gmtime_r
WallTime fromUtc(const CivilTime& c);
// Proleptic Gregorian. Parts out of range carry over, a missing month or day counts as the first.
std::int64_t dayNumber(Date d);                                    // since 1970-01-01
Date dateOfDayNumber(std::int64_t n);
std::optional<Date> parseDate(std::string_view s);                 // YYYY, YYYY-MM, YYYY-MM-DD; missing parts are 0
std::optional<WallTime> parseIso8601(std::string_view s);          // 2024-02-29T12:34:56[.5](Z|+01:00|+0100|+01)
std::string iso8601(WallTime t, int fractionDigits = 0);           // up to 6, cut off and not rounded
double unixSeconds(WallTime t);
WallTime fromUnixSeconds(double s);                                // saturates
double cocoaSeconds(WallTime t);                                   // since 2001, for old files
std::string clockLength(double seconds);                           // "3:07", "1:02:03"; cut off, "0:00" if negative or not finite

struct Clock {
    virtual ~Clock() = default;
    virtual WallTime wall() const = 0;
    virtual MonoTime awake() const = 0;                            // stops in sleep: CACurrentMediaTime, dispatch_time
    virtual MonoTime continuous() const = 0;                       // counts sleep
};
struct LocalCalendar {                                             // time zone rules come from the system
    virtual ~LocalCalendar() = default;
    virtual CivilTime local(WallTime t) const = 0;
    virtual WallTime startOfDay(Date d) const = 0;
    virtual std::string displayDate(WallTime t) const = 0;         // in the user's format
};
JL_END
