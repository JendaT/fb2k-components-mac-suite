#include <cmath>
#include <limits>
#include <random>
#include "common/DateTime.h"
#include "common/tests/Check.h"

using namespace jl;

namespace {
WallTime at(std::int64_t micros) { return WallTime(std::chrono::microseconds(micros)); }
WallTime atSecond(std::int64_t seconds) { return at(seconds * 1000000); }
std::string dateText(std::string_view s) {
    const auto d = parseDate(s);
    return d ? std::to_string(d->year) + '/' + std::to_string(d->month) + '/' + std::to_string(d->day) : "none";
}
std::string isoText(std::string_view s) {
    const auto t = parseIso8601(s);
    return t ? iso8601(*t, 6) : "none";
}
constexpr std::int64_t kMost = std::numeric_limits<std::int64_t>::max(), kLeast = std::numeric_limits<std::int64_t>::min();
}

TEST(dayNumbers) {
    CHECK_EQ(dayNumber({1970, 1, 1}), 0);
    CHECK_EQ(dayNumber({1969, 12, 31}), -1);
    CHECK_EQ(dayNumber({2000, 3, 1}), 11017);
    CHECK_EQ(dayNumber({1, 1, 1}), -719162);
    CHECK_EQ(dayNumber({1999, 0, 0}), dayNumber({1999, 1, 1}));
    CHECK_EQ(dayNumber({1999, 5, 0}), dayNumber({1999, 5, 1}));
    CHECK_EQ(dayNumber({2023, 14, 30}), dayNumber({2024, 3, 1}));
    CHECK_EQ(dayNumber({2024, -1, 1}), dayNumber({2023, 11, 1}));
}

TEST(everyDayOf800Years) {
    static const int lengths[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    std::int64_t n = dayNumber({1600, 1, 1});
    int wrong = 0;
    for (int y = 1600; y < 2400; ++y)
        for (int m = 1; m <= 12; ++m) {
            const bool leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
            for (int d = 1; d <= lengths[m - 1] + (m == 2 && leap); ++d, ++n)
                wrong += dayNumber({y, m, d}) != n || dateOfDayNumber(n) != Date{y, m, d};
        }
    CHECK_EQ(wrong, 0);
}

TEST(dayNumbersOfAnySize) {
    std::mt19937_64 random(7);
    int wrong = 0;
    for (int i = 0; i < 200000; ++i) {
        const std::int64_t n = static_cast<std::int64_t>(random() % 1400000000000ULL) - 700000000000;
        wrong += dayNumber(dateOfDayNumber(n)) != n;
    }
    CHECK_EQ(wrong, 0);
    CHECK_EQ(dateOfDayNumber(kMost).year, std::numeric_limits<int>::max());
    CHECK_EQ(dateOfDayNumber(kLeast).year, std::numeric_limits<int>::min());
}

TEST(civilTime) {
    const CivilTime c = utcCivil(at(-1));
    CHECK(c.date == Date{1969, 12, 31});
    CHECK_EQ(c.hour, 23);
    CHECK_EQ(c.minute, 59);
    CHECK_EQ(c.second, 59);
    CHECK(fromUtc({{2024, 2, 29}, 12, 34, 56}) == atSecond(1709210096));
    CHECK(fromUtc({{2024, 2, 29}, 0, -1, 90}) == fromUtc({{2024, 2, 29}, 0, 0, 30}));
    CHECK(fromUtc({{std::numeric_limits<int>::max(), 1, 1}, 0, 0, 0}) == WallTime::max());
    CHECK(fromUtc({{std::numeric_limits<int>::min(), 1, 1}, 0, 0, 0}) == WallTime::min());
    CHECK_EQ(utcCivil(WallTime::max()).date.year, 294247);
    CHECK_EQ(utcCivil(WallTime::min()).date.year, -290308);
    std::mt19937_64 random(8);
    int wrong = 0;
    for (int i = 0; i < 100000; ++i) {
        const WallTime t = atSecond(static_cast<std::int64_t>(random() % 18000000000000ULL) - 9000000000000);
        wrong += fromUtc(utcCivil(t)) != t;
    }
    CHECK_EQ(wrong, 0);
}

TEST(parseDate) {
    CHECK_EQ(dateText("1999"), "1999/0/0");
    CHECK_EQ(dateText("1999-12"), "1999/12/0");
    CHECK_EQ(dateText("2024-02-29"), "2024/2/29");
    CHECK_EQ(dateText("2000-02-29"), "2000/2/29");
    for (const char* s : {"", "199", "19999", "0000", "1999-", "1999-1", "1999-13", "1999-00", "1999-00-00", "1999-01-00",
             "2023-02-29", "1900-02-29", "1999-04-31", "1999-01-01 ", " 1999", "1999/01/01", "1999-1-1", "1999-01-01T00:00:00Z",
             "-199", "+199", "19a9", "1999-01-1", "1999-0101"})
        CHECK_EQ(dateText(s), "none");
}

TEST(parseIso8601) {
    CHECK_EQ(isoText("2024-02-29T12:34:56Z"), "2024-02-29T12:34:56.000000Z");
    CHECK_EQ(isoText("2024-02-29T12:34:56z"), "2024-02-29T12:34:56.000000Z");
    CHECK_EQ(isoText("2024-02-29T12:34:56+01:00"), "2024-02-29T11:34:56.000000Z");
    CHECK_EQ(isoText("2024-02-29T12:34:56-0130"), "2024-02-29T14:04:56.000000Z");
    CHECK_EQ(isoText("2024-01-01T00:34:56.25+01"), "2023-12-31T23:34:56.250000Z");
    CHECK_EQ(isoText("2024-02-29T24:00:00Z"), "2024-03-01T00:00:00.000000Z");
    CHECK_EQ(isoText("2024-02-29T12:34:56.1234569999999999999999Z"), "2024-02-29T12:34:56.123456Z");
    CHECK_EQ(isoText("1960-02-29T12:34:56.75Z"), "1960-02-29T12:34:56.750000Z");
    for (const char* s : {"", "2024-02-29", "2024-02-29T12:34:56", "2024-02-29T12:34Z", "2024-02-29T12:34:56.Z", "2024-02-29T12:34:56,5Z",
             "2024-02-29T24:00:01Z", "2024-02-29T25:00:00Z", "2024-02-29T12:60:00Z", "2024-02-29T12:34:60Z", "2023-02-29T12:34:56Z",
             "2024-13-01T12:34:56Z", "2024-02-29T12:34:56+24:00", "2024-02-29T12:34:56+01:60", "2024-02-29T12:34:56+01:",
             "2024-02-29T12:34:56+1", "2024-02-29T12:34:56Z ", "2024-02-29T12:34:56Z+01", " 2024-02-29T12:34:56Z", "2024-02-29T12:34:56+01:00:00"})
        CHECK_EQ(isoText(s), "none");
}

TEST(iso8601) {
    CHECK_EQ(iso8601(at(1700000000123456)), "2023-11-14T22:13:20Z");
    CHECK_EQ(iso8601(at(1700000000123456), 1), "2023-11-14T22:13:20.1Z");
    CHECK_EQ(iso8601(at(1700000000123999), 3), "2023-11-14T22:13:20.123Z");
    CHECK_EQ(iso8601(at(1700000000000042), 9), "2023-11-14T22:13:20.000042Z");
    CHECK_EQ(iso8601(at(1), -1), "1970-01-01T00:00:00Z");
    CHECK_EQ(iso8601(at(-1), 3), "1969-12-31T23:59:59.999Z");
    CHECK_EQ(iso8601(WallTime::min(), 6), "-290308-12-21T19:59:05.224192Z");
    CHECK_EQ(iso8601(WallTime::max(), 6), "294247-01-10T04:00:54.775807Z");
    CHECK_EQ(iso8601(fromUtc({{33, 1, 2}, 0, 0, 0})), "0033-01-02T00:00:00Z");
    CHECK_EQ(iso8601(fromUtc({{12345, 1, 2}, 0, 0, 0})), "12345-01-02T00:00:00Z");
    CHECK_EQ(iso8601(fromUtc({{-5, 1, 2}, 0, 0, 0})), "-0005-01-02T00:00:00Z");
}

TEST(seconds) {
    CHECK_EQ(unixSeconds(at(1500000)), 1.5);
    CHECK_EQ(unixSeconds(at(-250000)), -0.25);
    CHECK(fromUnixSeconds(1.5) == at(1500000));
    CHECK(fromUnixSeconds(-0.0000004) == at(0));
    CHECK(fromUnixSeconds(std::nan("")) == at(0));
    CHECK(fromUnixSeconds(HUGE_VAL) == WallTime::max());
    CHECK(fromUnixSeconds(-HUGE_VAL) == WallTime::min());
    CHECK(fromUnixSeconds(1e300) == WallTime::max());
    CHECK(fromUnixSeconds(9223372036854.775808) == WallTime::max());
    CHECK(fromUnixSeconds(-1e13) == WallTime::min());
    CHECK_EQ(cocoaSeconds(atSecond(978307200)), 0.0);
    CHECK_EQ(cocoaSeconds(at(0)), -978307200.0);
    CHECK_NEAR(cocoaSeconds(WallTime::min()), -9224350344054.775, 0.01);
    std::mt19937_64 random(9);
    int wrong = 0;
    for (int i = 0; i < 100000; ++i) {
        // To the microsecond from 1902 to 2038. A double holds fewer digits further out.
        const std::int64_t since1970 = static_cast<std::int64_t>(random() % 2147483648000000ULL);
        wrong += fromUnixSeconds(unixSeconds(at(since1970))) != at(since1970);
        wrong += fromUnixSeconds(unixSeconds(at(-since1970))) != at(-since1970);
        wrong += fromUnixSeconds(cocoaSeconds(at(since1970)) + 978307200) != at(since1970);
    }
    CHECK_EQ(wrong, 0);
}

TEST(clockLength) {
    CHECK_EQ(clockLength(187), "3:07");
    CHECK_EQ(clockLength(3723), "1:02:03");
    CHECK_EQ(clockLength(0), "0:00");
    CHECK_EQ(clockLength(59.999), "0:59");
    CHECK_EQ(clockLength(3599), "59:59");
    CHECK_EQ(clockLength(3600), "1:00:00");
    CHECK_EQ(clockLength(360000), "100:00:00");
    for (const double v : {-1.0, -0.0, std::nan(""), HUGE_VAL, -HUGE_VAL}) CHECK_EQ(clockLength(v), "0:00");
    CHECK_EQ(clockLength(1e300), "2562047788015215:30:07");
}
