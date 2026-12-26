//
//  ReleaseDate.cpp
//

#include "tidal/ReleaseDate.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "tidal/TextRules.h"

JL_COMPONENT_BEGIN(tidal)

static constexpr Date kFirstGregorianDay{1582, 10, 15};
static constexpr std::int64_t kJulianDayOf1970 = 2440588;

static std::int64_t dayOfJulianDate(Date date) {
    const std::int64_t shift = (14 - date.month) / 12, year = date.year + 4800 - shift, month = date.month + 12 * shift - 3;
    return date.day + (153 * month + 2) / 5 + 365 * year + year / 4 - 32083 - kJulianDayOf1970;
}

static int daysInMonth(int year, int month, bool isJulian) {
    if (month == 2) return year % 4 == 0 && (isJulian || year % 100 != 0 || year % 400 == 0) ? 29 : 28;
    return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
}

namespace {

class Reader {
public:
    explicit Reader(std::string_view text) : rest_(text) {}

    // A number after any space and marks of the writing direction.
    std::optional<std::int64_t> number() {
        skip([](char32_t c) { return isPatternSpace(c) || c == 0x200E || c == 0x200F; });
        skip([](char32_t c) { return isDirectionMark(c) || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069); });
        std::optional<std::int64_t> value;
        while (!rest_.empty()) {
            std::size_t next = 0;
            readCharacter(rest_, next);
            // Digits of other scripts count, which leadingInt knows: after a 1 they give 10 to 19.
            const std::int64_t digit = num::leadingInt("1" + std::string(rest_.substr(0, next))) - 10;
            if (digit < 0) break;
            value = value.value_or(0) * 10 + digit;
            if (*value > INT32_MAX) return std::nullopt;
            rest_.remove_prefix(next);
        }
        return value;
    }

    // A "-", or a run of "-/.," and space that begins with another of them.
    bool separator() {
        skip(isDirectionMark);
        if (rest_.starts_with('-')) {
            rest_.remove_prefix(1);
            return true;
        }
        const std::size_t before = rest_.size();
        skip([](char32_t c) { return isPatternSpace(c) || isDirectionMark(c) || c == '-' || c == '/' || c == '.' || c == ','; });
        return rest_.size() < before;
    }

    bool atEnd() const { return text::trim(rest_, text::TrimSet::Whitespace).empty(); }

private:
    static bool isDirectionMark(char32_t c) { return c == 0x61C || c == 0x200E || c == 0x200F; }

    template <class Set> void skip(Set contains) {
        while (!rest_.empty()) {
            std::size_t next = 0;
            if (!contains(readCharacter(rest_, next))) return;
            rest_.remove_prefix(next);
        }
    }

    std::string_view rest_;
};

}

// Days up to 31 in every month.
static std::optional<Date> readDate(std::string_view text, int firstYear) {
    Reader reader(text);
    std::optional<std::int64_t> year = reader.number();
    if (!year || !reader.separator()) return std::nullopt;
    const std::optional<std::int64_t> month = reader.number();
    if (!month || !reader.separator()) return std::nullopt;
    const std::optional<std::int64_t> day = reader.number();
    if (!day || !reader.atEnd()) return std::nullopt;

    // As Foundation reads a year with a digit too many in front.
    if (*year >= 12000 && *year < 12100) *year -= *year < 12050 ? 10000 : 10100;
    if (*year < firstYear || *year > 144683 || *month < 1 || *month > 12 || *day < 1 || *day > 31) return std::nullopt;
    return Date{static_cast<int>(*year), static_cast<int>(*month), static_cast<int>(*day)};
}

static bool isJulian(Date date) { return date < kFirstGregorianDay; }

// A day the month doesn't have carries over into the next one.
static WallTime startOfDay(Date date) {
    return WallTime(std::chrono::days(isJulian(date) ? dayOfJulianDate(date) : dayNumber(date)));
}

std::optional<WallTime> parseReleaseDate(std::string_view text) {
    const auto date = readDate(text, 1);
    if (!date || date->day > daysInMonth(date->year, date->month, isJulian(*date))) return std::nullopt;
    return startOfDay(*date);
}

std::optional<WallTime> trackReleaseDate(std::string_view text) {
    if (text::utf16Length(text) < 10) return std::nullopt;
    return parseReleaseDate(cutUtf16(text, 10));
}

std::optional<WallTime> albumReleaseDate(std::string_view text) {
    if (text::utf16Length(text) < 10) return std::nullopt;
    return parseReleaseDate(text);
}

std::optional<WallTime> updatedDate(std::string_view text) {
    constexpr std::size_t dateLength = 10;
    if (text.size() > dateLength && text[dateLength] == 'T' && text.find('.') == std::string_view::npos) {
        // The day by the calendar above, the time as on any other day. NSISO8601DateFormatter, unlike the plain date's
        // formatter, carries 30 February over into March and knows a year 0.
        const auto day = readDate(text.substr(0, dateLength), 0);
        const std::string_view epoch = "1970-01-01";
        const auto time = parseIso8601(std::string(epoch) + std::string(text.substr(dateLength)));
        if (day && time) return startOfDay(*day) + time->time_since_epoch();
    }
    return albumReleaseDate(text);
}

static Date calendarDate(WallTime date) {
    const std::int64_t day = std::chrono::floor<std::chrono::days>(date).time_since_epoch().count();
    if (day >= dayNumber(kFirstGregorianDay)) return dateOfDayNumber(day);
    const std::int64_t count = day + kJulianDayOf1970 + 32082, year = (4 * count + 3) / 1461;
    const std::int64_t dayOfYear = count - 1461 * year / 4, month = (5 * dayOfYear + 2) / 153;  // both from 1 March
    return {static_cast<int>(year - 4800 + month / 10), static_cast<int>(month + 3 - 12 * (month / 10)),
            static_cast<int>(dayOfYear - (153 * month + 2) / 5 + 1)};
}

int calendarYear(WallTime date) { return calendarDate(date).year; }

std::string dateText(WallTime date) {
    const Date day = calendarDate(date);
    const auto padded = [](int number, std::size_t width) {
        std::string digits = std::to_string(number);
        return digits.size() < width ? std::string(width - digits.size(), '0') + digits : digits;
    };
    return padded(day.year, 4) + "-" + padded(day.month, 2) + "-" + padded(day.day, 2);
}

JL_COMPONENT_END
