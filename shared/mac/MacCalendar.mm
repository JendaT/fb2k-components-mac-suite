#include "Bridge.h"
#include "Services.h"
#include <atomic>
#include <mutex>
JL_BEGIN
namespace {
NSDate* date(WallTime t) { return [NSDate dateWithTimeIntervalSince1970:unixSeconds(t)]; }

NSDateFormatterStyle styleOf(DateStyle s) {
    switch (s) {
        case DateStyle::None: return NSDateFormatterNoStyle;
        case DateStyle::Short: return NSDateFormatterShortStyle;
        case DateStyle::Medium: return NSDateFormatterMediumStyle;
    }
    return NSDateFormatterMediumStyle;
}

class MacCalendar final : public LocalCalendar {
public:
    explicit MacCalendar(DateText style) : style_(style) {
        const auto stale = stale_;
        // A formatter keeps the region settings it was made with.
        for (NSNotificationName name in @[NSCurrentLocaleDidChangeNotification, NSSystemTimeZoneDidChangeNotification])
            [observers_ addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification*) { *stale = true; }]];
    }
    ~MacCalendar() override { for (id o in observers_) [NSNotificationCenter.defaultCenter removeObserver:o]; }

    CivilTime local(WallTime t) const override {
        @autoreleasepool { return utcCivil(t + std::chrono::seconds([NSTimeZone.defaultTimeZone secondsFromGMTForDate:date(t)])); }
    }
    // Not always 0:00: in some zones the clock goes forward at midnight.
    WallTime startOfDay(Date d) const override {
        @autoreleasepool {
            NSCalendar* calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
            calendar.timeZone = NSTimeZone.defaultTimeZone;
            const Date day = dateOfDayNumber(dayNumber(d));        // the parts within their range
            NSDateComponents* noon = [NSDateComponents new];
            noon.year = day.year; noon.month = day.month; noon.day = day.day; noon.hour = 12;
            NSDate* at = [calendar dateFromComponents:noon];
            return at ? fromUnixSeconds([calendar startOfDayForDate:at].timeIntervalSince1970) : fromUtc({day});
        }
    }
    std::string displayDate(WallTime t) const override {
        @autoreleasepool {
            std::lock_guard lock(mutex_);
            NSTimeZone* zone = NSTimeZone.defaultTimeZone;
            if (stale_->exchange(false) || !formatter_ || ![formatter_.timeZone isEqualToTimeZone:zone]) {
                formatter_ = [NSDateFormatter new];
                formatter_.dateStyle = styleOf(style_.date);
                formatter_.timeStyle = styleOf(style_.time);
                formatter_.timeZone = zone;
            }
            return str([formatter_ stringFromDate:date(t)]);
        }
    }
private:
    const DateText style_;
    const std::shared_ptr<std::atomic<bool>> stale_ = std::make_shared<std::atomic<bool>>(false);
    NSMutableArray* const observers_ = [NSMutableArray array];
    mutable std::mutex mutex_;
    mutable NSDateFormatter* formatter_ = nil;
};
}
std::shared_ptr<LocalCalendar> makeCalendar(DateText style) { return std::make_shared<MacCalendar>(style); }
JL_END
