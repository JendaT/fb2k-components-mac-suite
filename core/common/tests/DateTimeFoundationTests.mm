#import <Foundation/Foundation.h>
#include <random>
#include <time.h>
#include "common/DateTime.h"
#include "common/tests/Check.h"

// core beside gmtime_r and Foundation's formatters on random times.

using namespace jl;

namespace {
std::int64_t between(std::mt19937_64& random, std::int64_t least, std::int64_t most) {
    return least + static_cast<std::int64_t>(random() % static_cast<std::uint64_t>(most - least + 1));
}
WallTime atMillis(std::int64_t ms) { return WallTime(std::chrono::milliseconds(ms)); }
std::string utf8(NSString* s) { return s.UTF8String; }
// Before it Foundation counts in the Julian calendar.
constexpr std::int64_t kGregorianStart = -12219292800, kYear10000 = 253402300800;
}

TEST(civilTimeIsThatOfGmtime) {
    std::mt19937_64 random(20261224);
    int wrong = 0;
    for (int i = 0; i < 200000; ++i) {
        const std::int64_t limit = i % 2 ? 9223372036854 : 10000000000;
        const std::int64_t seconds = between(random, -limit, limit);
        const time_t t = seconds;
        tm expected = {};
        gmtime_r(&t, &expected);
        const CivilTime c = utcCivil(WallTime(std::chrono::seconds(seconds)));
        wrong += c.date != Date{expected.tm_year + 1900, expected.tm_mon + 1, expected.tm_mday} || c.hour != expected.tm_hour
            || c.minute != expected.tm_min || c.second != expected.tm_sec;
        wrong += fromUtc(c) != WallTime(std::chrono::seconds(seconds));
    }
    CHECK_EQ(wrong, 0);
}

TEST(iso8601IsThatOfFoundation) {
    NSISO8601DateFormatter* whole = [NSISO8601DateFormatter new];
    NSISO8601DateFormatter* fraction = [NSISO8601DateFormatter new];
    fraction.formatOptions |= NSISO8601DateFormatWithFractionalSeconds;
    std::mt19937_64 random(1);
    for (int i = 0; i < 10000; ++i) @autoreleasepool {
        const std::int64_t seconds = between(random, kGregorianStart, kYear10000 * 2), ms = between(random, 0, 999);
        const WallTime t = atMillis(seconds * 1000 + ms);
        CHECK_EQ(iso8601(atMillis(seconds * 1000)), utf8([whole stringFromDate:[NSDate dateWithTimeIntervalSince1970:static_cast<double>(seconds)]]));
        CHECK_EQ(iso8601(t, 3), utf8([fraction stringFromDate:[NSDate dateWithTimeIntervalSince1970:unixSeconds(t)]]));
        CHECK_NEAR(cocoaSeconds(t), [NSDate dateWithTimeIntervalSince1970:unixSeconds(t)].timeIntervalSinceReferenceDate, 1e-4);
    }
}

TEST(parseIso8601IsThatOfFoundation) {
    NSISO8601DateFormatter* whole = [NSISO8601DateFormatter new];
    NSISO8601DateFormatter* fraction = [NSISO8601DateFormatter new];
    fraction.formatOptions |= NSISO8601DateFormatWithFractionalSeconds;
    std::mt19937_64 random(2);
    int accepted = 0;
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        // Every part is at times out of its range. Foundation turns 30 February into 1 March, and core refuses it.
        const auto part = [&](std::int64_t least, std::int64_t most) {
            return static_cast<int>(random() % 40 == 0 ? between(random, least - 1 < 0 ? 0 : least - 1, most + 2) : between(random, least, most));
        };
        char text[80];
        int n = std::snprintf(text, sizeof text, "%04d-%02d-%02dT%02d:%02d:%02d", part(1583, 9999), part(1, 12), part(1, 28), part(0, 23),
                              part(0, 59), part(0, 59));
        const bool hasFraction = random() % 2;
        if (hasFraction) n += std::snprintf(text + n, sizeof text - n, ".%03d", part(0, 997));
        static const char* const zones[] = {"Z", "z", "%c%02d:%02d", "%c%02d%02d", "%c%02d", ""};
        std::snprintf(text + n, sizeof text - n, zones[random() % 6], random() % 2 ? '+' : '-', part(0, 18), part(0, 59));
        // Core refuses hour 24 with minutes, and offsets of 60 minutes, which Foundation reads in its own way.
        NSDate* expected = [hasFraction ? fraction : whole dateFromString:@(text)];
        const auto t = parseIso8601(text);
        if (t) {
            ++accepted;
            CHECK(expected != nil);
            CHECK_NEAR(unixSeconds(*t), expected.timeIntervalSince1970, 1e-4);
        } else if (expected) {
            const std::string_view s = text;
            const bool lenient = s.substr(8, 2) > "28" || s.substr(11, 2) == "24" || s.ends_with("60") || s.ends_with("61");
            CHECK(lenient);
        }
    }
    CHECK(accepted > 10000);
}

TEST(parseDateIsThatOfTheTidalFormatter) {
    NSDateFormatter* formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd";
    std::mt19937_64 random(3);
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        char text[40];
        std::snprintf(text, sizeof text, "%04d-%02d-%02d", static_cast<int>(between(random, 1583, 9999)),
                      static_cast<int>(between(random, 0, 13)), static_cast<int>(between(random, 0, 32)));
        NSDate* expected = [formatter dateFromString:@(text)];
        const auto d = parseDate(text);
        CHECK_EQ(d.has_value(), expected != nil);
        if (d && expected) CHECK_EQ(static_cast<double>(dayNumber(*d)) * 86400, expected.timeIntervalSince1970);
    }
}
