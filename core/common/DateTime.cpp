#include "common/DateTime.h"
#include <algorithm>
#include <cmath>
#include <limits>

JL_BEGIN
namespace {
constexpr std::int64_t kSecondsPerDay = 86400;
constexpr std::int64_t kMicros = 1000000;
constexpr std::int64_t kCocoaEpoch = 978307200;                    // 2001-01-01 in Unix seconds
constexpr std::int64_t kDaysPer400Years = 146097;

std::int64_t floorDiv(std::int64_t a, std::int64_t b) { return a / b - (a % b < 0 ? 1 : 0); }
std::int64_t microsOfSecond(WallTime t) {
    const std::int64_t rest = t.time_since_epoch().count() % kMicros;
    return rest < 0 ? rest + kMicros : rest;
}

std::string padded(std::int64_t v, std::size_t digits) {
    std::string s = std::to_string(v < 0 ? -v : v);
    if (s.size() < digits) s.insert(0, digits - s.size(), '0');
    return v < 0 ? "-" + s : s;
}

int daysInMonth(int year, int month) {
    if (month == 2) return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28;
    return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
}
bool isRealDay(const Date& d) {
    return d.month >= 1 && d.month <= 12 && d.day >= 1 && d.day <= daysInMonth(d.year, d.month);
}

// Reads from the front of the text; one failure makes all that follows fail.
class Reader {
public:
    explicit Reader(std::string_view s) : rest_(s) {}
    bool take(char c) {
        if (rest_.empty() || rest_.front() != c) return false;
        rest_.remove_prefix(1);
        return true;
    }
    void expect(char c) { ok_ = take(c) && ok_; }
    int digits(int count) {
        int v = 0;
        for (int i = 0; i < count; ++i) {
            const int d = digit();
            if (d < 0) { ok_ = false; return 0; }
            v = v * 10 + d;
        }
        return v;
    }
    int digit() {                                                  // -1 if there's none
        if (rest_.empty() || rest_.front() < '0' || rest_.front() > '9') return -1;
        const int d = rest_.front() - '0';
        rest_.remove_prefix(1);
        return d;
    }
    bool atEnd() const { return rest_.empty(); }
    bool ok() const { return ok_; }
private:
    std::string_view rest_;
    bool ok_ = true;
};
}

std::int64_t dayNumber(Date d) {
    // Years are counted from March, so that the leap day is the last of its year.
    const std::int64_t months = std::int64_t{d.month == 0 ? 1 : d.month} - 1;
    const std::int64_t month = months - floorDiv(months, 12) * 12;                    // 0 is January
    const std::int64_t year = d.year + floorDiv(months, 12) - (month < 2 ? 1 : 0);
    const std::int64_t era = floorDiv(year, 400), yearOfEra = year - era * 400;
    const std::int64_t dayOfYear = (153 * ((month + 10) % 12) + 2) / 5;
    return era * kDaysPer400Years + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        + (d.day == 0 ? 1 : d.day) - 1 - 719468;                                      // 0000-03-01 to 1970-01-01
}

Date dateOfDayNumber(std::int64_t n) {
    static const std::int64_t first = dayNumber({std::numeric_limits<int>::min(), 1, 1});
    static const std::int64_t last = dayNumber({std::numeric_limits<int>::max(), 12, 31});
    n = std::clamp(n, first, last) + 719468;
    const std::int64_t era = floorDiv(n, kDaysPer400Years), dayOfEra = n - era * kDaysPer400Years;
    const std::int64_t yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365;
    const std::int64_t dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
    const std::int64_t fromMarch = (5 * dayOfYear + 2) / 153;
    const std::int64_t month = fromMarch < 10 ? fromMarch + 3 : fromMarch - 9;
    return {static_cast<int>(era * 400 + yearOfEra + (month <= 2 ? 1 : 0)), static_cast<int>(month),
            static_cast<int>(dayOfYear - (153 * fromMarch + 2) / 5 + 1)};
}

CivilTime utcCivil(WallTime t) {
    const std::int64_t seconds = floorDiv(t.time_since_epoch().count(), kMicros);
    const std::int64_t day = floorDiv(seconds, kSecondsPerDay);
    const int rest = static_cast<int>(seconds - day * kSecondsPerDay);
    return {dateOfDayNumber(day), rest / 3600, rest / 60 % 60, rest % 60};
}

WallTime fromUtc(const CivilTime& c) {
    const std::int64_t seconds = dayNumber(c.date) * kSecondsPerDay + std::int64_t{c.hour} * 3600
        + std::int64_t{c.minute} * 60 + c.second;
    if (seconds > std::numeric_limits<std::int64_t>::max() / kMicros) return WallTime::max();
    if (seconds < std::numeric_limits<std::int64_t>::min() / kMicros) return WallTime::min();
    return WallTime(std::chrono::microseconds(seconds * kMicros));
}

std::optional<Date> parseDate(std::string_view s) {
    Reader in(s);
    Date d;
    d.year = in.digits(4);
    if (!in.atEnd()) {
        in.expect('-');
        d.month = in.digits(2);
        if (!in.atEnd()) {
            in.expect('-');
            d.day = in.digits(2);
            if (!isRealDay(d)) return std::nullopt;
        } else if (d.month < 1 || d.month > 12) {
            return std::nullopt;
        }
    }
    if (!in.ok() || !in.atEnd() || d.year == 0) return std::nullopt;   // year 0 means "missing"
    return d;
}

std::optional<WallTime> parseIso8601(std::string_view s) {
    Reader in(s);
    CivilTime c;
    c.date.year = in.digits(4);
    in.expect('-');
    c.date.month = in.digits(2);
    in.expect('-');
    c.date.day = in.digits(2);
    in.expect('T');
    c.hour = in.digits(2);
    in.expect(':');
    c.minute = in.digits(2);
    in.expect(':');
    c.second = in.digits(2);
    if (!in.ok() || !isRealDay(c.date)) return std::nullopt;
    if (c.hour > 23 && !(c.hour == 24 && c.minute == 0 && c.second == 0)) return std::nullopt;
    if (c.minute > 59 || c.second > 59) return std::nullopt;

    std::int64_t micros = 0;
    if (in.take('.')) {
        int d = in.digit();
        if (d < 0) return std::nullopt;
        for (std::int64_t unit = kMicros / 10; d >= 0; unit /= 10, d = in.digit()) micros += d * unit;
    }

    if (!in.take('Z') && !in.take('z')) {
        const bool ahead = in.take('+');
        if (!ahead) in.expect('-');
        const int hours = in.digits(2);
        int minutes = 0;
        if (!in.atEnd()) {
            in.take(':');
            minutes = in.digits(2);
        }
        if (hours > 23 || minutes > 59) return std::nullopt;
        c.minute -= (ahead ? 1 : -1) * (hours * 60 + minutes);
    }
    if (!in.ok() || !in.atEnd()) return std::nullopt;
    return fromUtc(c) + std::chrono::microseconds(micros);
}

std::string iso8601(WallTime t, int fractionDigits) {
    const CivilTime c = utcCivil(t);
    std::string out = padded(c.date.year, 4) + '-' + padded(c.date.month, 2) + '-' + padded(c.date.day, 2) + 'T'
        + padded(c.hour, 2) + ':' + padded(c.minute, 2) + ':' + padded(c.second, 2);
    if (fractionDigits > 0) {
        const std::string micros = padded(microsOfSecond(t), 6);
        out += '.' + micros.substr(0, static_cast<std::size_t>(std::min(fractionDigits, 6)));
    }
    return out + 'Z';
}

double unixSeconds(WallTime t) { return static_cast<double>(t.time_since_epoch().count()) / static_cast<double>(kMicros); }

WallTime fromUnixSeconds(double s) {
    if (std::isnan(s)) return WallTime{};
    const double micros = std::round(s * static_cast<double>(kMicros));
    constexpr double kLimit = 9223372036854775808.0;               // 2^63
    if (micros >= kLimit) return WallTime::max();
    if (micros < -kLimit) return WallTime::min();
    return WallTime(std::chrono::microseconds(static_cast<std::int64_t>(micros)));
}

double cocoaSeconds(WallTime t) {
    // Whole seconds and the rest apart: the difference of the counts could overflow.
    const std::int64_t seconds = floorDiv(t.time_since_epoch().count(), kMicros);
    return static_cast<double>(seconds - kCocoaEpoch) + static_cast<double>(microsOfSecond(t)) / static_cast<double>(kMicros);
}

std::string clockLength(double seconds) {
    constexpr double kLimit = 9223372036854775808.0;               // 2^63
    std::int64_t whole = 0;
    if (std::isfinite(seconds) && seconds > 0)
        whole = seconds < kLimit ? static_cast<std::int64_t>(seconds) : std::numeric_limits<std::int64_t>::max();
    const std::int64_t hours = whole / 3600, minutes = whole / 60 % 60;
    std::string out = hours > 0 ? std::to_string(hours) + ':' + padded(minutes, 2) : std::to_string(minutes);
    return out + ':' + padded(whole % 60, 2);
}
JL_END
