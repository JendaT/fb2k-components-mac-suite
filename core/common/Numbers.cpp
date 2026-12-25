#include "common/Numbers.h"
#include "common/Text.h"
#include <algorithm>
#include <bit>
#include <charconv>
#include <cmath>
#include <iterator>
#include <limits>
#if !defined(_WIN32)
#include <stdlib.h>
#include <xlocale.h>
#endif

JL_BEGIN
namespace num {
namespace {
// Digits as NSString reads them: ASCII and the decimal digits of other scripts, each a run of ten from its zero.
constexpr std::uint16_t kZeros[] = {
    0x0030, 0x0660, 0x06F0, 0x07C0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66,
    0x0DE6, 0x0E50, 0x0ED0, 0x0F20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90, 0x1B50,
    0x1BB0, 0x1C40, 0x1C50, 0xA620, 0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0, 0xFF10};

// The digits above U+FFFF, which NSString doesn't read as numbers.
constexpr struct { std::uint32_t first, count; } kHighDigits[] = {
    {0x104A0, 10}, {0x10D30, 10}, {0x10D40, 10}, {0x11066, 10}, {0x110F0, 10}, {0x11136, 10}, {0x111D0, 10}, {0x112F0, 10},
    {0x11450, 10}, {0x114D0, 10}, {0x11650, 10}, {0x116C0, 10}, {0x116D0, 20}, {0x11730, 10}, {0x118E0, 10}, {0x11950, 10},
    {0x11BF0, 10}, {0x11C50, 10}, {0x11D50, 10}, {0x11DA0, 10}, {0x11DE0, 10}, {0x11F50, 10}, {0x16130, 10}, {0x16A60, 10},
    {0x16AC0, 10}, {0x16B50, 10}, {0x16D70, 10}, {0x1CCF0, 10}, {0x1D7CE, 50}, {0x1E140, 10}, {0x1E2F0, 10}, {0x1E4F0, 10},
    {0x1E5F1, 10}, {0x1E950, 10}, {0x1FBF0, 10}};

struct Character { std::uint32_t code = 0; std::size_t size = 0; };

// No space or digit that counts lies above U+FFFF, so longer sequences end the number, as malformed ones do.
Character characterAt(std::string_view s, std::size_t at) {
    const auto byte = [&](std::size_t i) -> std::uint32_t {
        return at + i < s.size() ? static_cast<unsigned char>(s[at + i]) : 0u;
    };
    const auto follows = [&](std::size_t i) { return (byte(i) & 0xC0) == 0x80; };
    const std::uint32_t first = byte(0);
    if (first < 0x80) return {first, 1};
    if (first >= 0xC2 && first < 0xE0 && follows(1)) return {(first & 0x1F) << 6 | (byte(1) & 0x3F), 2};
    if ((first & 0xF0) == 0xE0 && follows(1) && follows(2)) {
        const std::uint32_t code = (first & 0x0F) << 12 | (byte(1) & 0x3F) << 6 | (byte(2) & 0x3F);
        if (code >= 0x800) return {code, 3};
    }
    return {0, 0};
}

bool isDigit(char c) { return c >= '0' && c <= '9'; }

class Scanner {
public:
    explicit Scanner(std::string_view s) : s_(s) {}
    // Line breaks aren't skipped, U+200B is.
    void skipSpace() {
        for (;;) {
            const Character c = characterAt(s_, at_);
            const std::uint32_t u = c.code;
            if (u != 0x09 && u != 0x20 && u != 0xA0 && u != 0x1680 && !(u >= 0x2000 && u <= 0x200B) && u != 0x202F
                && u != 0x205F && u != 0x3000) return;
            at_ += c.size;
        }
    }
    bool take(char wanted) {
        if (at_ >= s_.size() || s_[at_] != wanted) return false;
        ++at_;
        return true;
    }
    std::optional<int> digit() {
        const Character c = characterAt(s_, at_);
        const auto* after = std::upper_bound(std::begin(kZeros), std::end(kZeros), c.code);
        if (at_ >= s_.size() || after == std::begin(kZeros) || c.code - *(after - 1) > 9) return std::nullopt;
        at_ += c.size;
        return static_cast<int>(c.code - *(after - 1));
    }
    bool digits(std::string& to) {
        const std::size_t before = to.size();
        while (const auto d = digit()) to += static_cast<char>('0' + *d);
        return to.size() > before;
    }
private:
    std::string_view s_;
    std::size_t at_ = 0;
};

// The nearest double, ties to even; infinity or 0 with the sign if out of range. The text is a checked decimal number.
double nearest(const std::string& text) {
#if defined(_WIN32)
    // Out of range, Microsoft's from_chars still stores the infinity or the zero.
    double v = 0;
    std::from_chars(text.data(), text.data() + text.size(), v);
    return v;
#else
    return strtod_l(text.c_str(), nullptr, nullptr);       // a null locale is the C locale
#endif
}

template <class T> std::optional<T> whole(std::string_view s, int base) {
    if (base < 2 || base > 36) return std::nullopt;
    T v{};
    const auto [end, error] = std::from_chars(s.data(), s.data() + s.size(), v, base);
    if (error != std::errc() || end != s.data() + s.size()) return std::nullopt;
    return v;
}

// 0.<digits> times 10^point, without zeros at either end. No digits is zero.
struct Decimal { std::string digits; int point = 0; };

void trim(Decimal& d) {
    while (!d.digits.empty() && d.digits.back() == '0') d.digits.pop_back();
    if (d.digits.empty()) d.point = 0;
}

// Every digit of a finite value: a double is m * 2^e, and with e < 0 that is m * 5^-e / 10^-e.
Decimal exact(double v) {
    const auto bits = std::bit_cast<std::uint64_t>(v);
    std::uint64_t m = bits & ((1ull << 52) - 1);
    int e = static_cast<int>(bits >> 52 & 0x7FF);
    if (e) m |= 1ull << 52;
    else e = 1;
    if (!m) return {};
    e -= 1075;
    const int even = std::countr_zero(m);
    m >>= even;
    e += even;

    constexpr std::uint32_t kLimb = 1'000'000'000;
    std::vector<std::uint32_t> limbs;                      // lowest first
    for (; m; m /= kLimb) limbs.push_back(static_cast<std::uint32_t>(m % kLimb));
    const auto multiply = [&](std::uint32_t by) {
        std::uint64_t carry = 0;
        for (std::uint32_t& limb : limbs) {
            carry += static_cast<std::uint64_t>(limb) * by;
            limb = static_cast<std::uint32_t>(carry % kLimb);
            carry /= kLimb;
        }
        for (; carry; carry /= kLimb) limbs.push_back(static_cast<std::uint32_t>(carry % kLimb));
    };
    int left = e;
    for (; left >= 29; left -= 29) multiply(1u << 29);
    if (left > 0) multiply(1u << left);
    for (; left <= -13; left += 13) multiply(1'220'703'125);   // 5^13
    for (; left < 0; ++left) multiply(5);

    Decimal d;
    for (std::size_t i = limbs.size(); i-- > 0;) {
        char part[9];
        std::uint32_t limb = limbs[i];
        for (int k = 9; k-- > 0; limb /= 10) part[k] = static_cast<char>('0' + limb % 10);
        d.digits.append(part, sizeof part);
    }
    d.digits.erase(0, d.digits.find_first_not_of('0'));
    d.point = static_cast<int>(d.digits.size()) + std::min(e, 0);
    trim(d);
    return d;
}

Decimal cut(const Decimal& d, std::size_t count, bool up) {
    Decimal r{d.digits.substr(0, count), d.point};
    if (up) {
        while (!r.digits.empty() && r.digits.back() == '9') r.digits.pop_back();
        if (r.digits.empty()) {
            r.digits = "1";
            ++r.point;
        } else {
            ++r.digits.back();
        }
    }
    trim(r);
    return r;
}

// To the first <count> digits. A tie goes to the even digit: the value is exact, so a tie is a real one.
Decimal rounded(const Decimal& d, std::int64_t count) {
    if (count < 0) return {};
    const auto n = static_cast<std::size_t>(count);
    if (n >= d.digits.size()) return d;
    const bool odd = n > 0 && (d.digits[n - 1] - '0') % 2 == 1;
    return cut(d, n, d.digits[n] > '5' || (d.digits[n] == '5' && (n + 1 < d.digits.size() || odd)));
}

std::string positional(const Decimal& d, std::size_t decimals) {
    const std::size_t before = d.point > 0 ? static_cast<std::size_t>(d.point) : 0;
    std::string out = d.digits.substr(0, before);
    out.append(before - out.size(), '0');
    if (!before) out = "0";
    if (!decimals) return out;
    out += '.';
    const std::size_t end = out.size() + decimals;
    if (d.point < 0) out.append(std::min(decimals, static_cast<std::size_t>(-d.point)), '0');
    if (d.digits.size() > before) out.append(d.digits, before, end - out.size());
    out.append(end - out.size(), '0');
    return out;
}

// As %g does: positional for exponents from -4 to below the limit.
std::string general(const Decimal& d, int limit) {
    if (d.digits.empty()) return "0";
    const int exponent = d.point - 1;
    const auto count = static_cast<int>(d.digits.size());
    if (exponent >= -4 && exponent < limit) return positional(d, static_cast<std::size_t>(std::max(0, count - d.point)));
    std::string out = d.digits.substr(0, 1);
    if (count > 1) out.append(1, '.').append(d.digits, 1);
    out += exponent < 0 ? "e-" : "e+";
    const int size = std::abs(exponent);
    if (size < 10) out += '0';
    return out + std::to_string(size);
}

std::string signedText(double v, std::string magnitude) {
    if (std::signbit(v)) magnitude.insert(0, 1, '-');
    return magnitude;
}
std::string notFinite(double v) { return std::isnan(v) ? "nan" : v < 0 ? "-inf" : "inf"; }
}

bool isDecimalDigit(char32_t c) {
    if (c > 0xFFFF) return std::ranges::any_of(kHighDigits, [&](const auto& r) { return c >= r.first && c - r.first < r.count; });
    const auto* after = std::upper_bound(std::begin(kZeros), std::end(kZeros), c);
    return after != std::begin(kZeros) && c - *(after - 1) <= 9;
}
bool areDecimalDigits(std::string_view s) {
    const auto units = text::toUtf16(s);
    if (!units || units->empty()) return false;
    for (std::size_t i = 0; i < units->size(); ++i) {
        char32_t c = (*units)[i];
        if (c >= 0xD800 && c < 0xDC00) c = ((c - 0xD7C0) << 10) + ((*units)[++i] - 0xDC00u);
        if (!isDecimalDigit(c)) return false;
    }
    return true;
}

std::optional<std::int64_t> parseInt(std::string_view s, int base) { return whole<std::int64_t>(s, base); }
std::optional<std::uint64_t> parseUInt(std::string_view s, int base) { return whole<std::uint64_t>(s, base); }

std::optional<double> parseDouble(std::string_view s) {
    std::size_t at = !s.empty() && s[0] == '-';
    const auto digits = [&] {
        const std::size_t from = at;
        while (at < s.size() && isDigit(s[at])) ++at;
        return at > from;
    };
    bool any = digits();
    if (at < s.size() && s[at] == '.') {
        ++at;
        any = digits() || any;
    }
    if (!any) return std::nullopt;
    if (at < s.size() && (s[at] == 'e' || s[at] == 'E')) {
        ++at;
        if (at < s.size() && (s[at] == '+' || s[at] == '-')) ++at;
        if (!digits()) return std::nullopt;
    }
    if (at != s.size()) return std::nullopt;
    const double v = nearest(std::string(s));
    if (!std::isfinite(v)) return std::nullopt;
    return v;
}

std::int64_t leadingInt(std::string_view s) {
    Scanner in(s);
    in.skipSpace();
    const bool negative = in.take('-');
    if (!negative) in.take('+');
    in.skipSpace();                                        // -integerValue reads "- 5" as -5, -doubleValue as 0
    const std::uint64_t limit = static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max()) + (negative ? 1 : 0);
    std::uint64_t v = 0;
    while (const auto d = in.digit()) {
        const auto digit = static_cast<std::uint64_t>(*d);
        v = v > (limit - digit) / 10 ? limit : v * 10 + digit;
    }
    return static_cast<std::int64_t>(negative ? 0 - v : v);
}

double leadingDouble(std::string_view s) {
    Scanner in(s);
    in.skipSpace();
    std::string text;
    if (in.take('-')) text = "-";
    else in.take('+');
    bool any = in.digits(text);
    if (in.take('.')) {
        text += '.';
        any = in.digits(text) || any;
    }
    if (!any) return 0;
    if (in.take('e') || in.take('E')) {
        std::string exponent = in.take('-') ? "e-" : "e";
        if (exponent.size() == 1) in.take('+');
        if (in.digits(exponent)) text += exponent;
    }
    return nearest(text);
}

std::string fixed(double v, int decimals) {
    if (!std::isfinite(v)) return notFinite(v);
    if (decimals < 0) decimals = 6;
    const Decimal d = exact(v);
    return signedText(v, positional(rounded(d, std::int64_t{d.point} + decimals), static_cast<std::size_t>(decimals)));
}

std::string significant(double v, int digits) {
    if (!std::isfinite(v)) return notFinite(v);
    digits = digits < 0 ? 6 : std::max(digits, 1);
    return signedText(v, general(rounded(exact(v), digits), digits));
}

std::string shortest(double v) {
    if (!std::isfinite(v)) return notFinite(v);
    const Decimal d = exact(v);
    const double magnitude = std::fabs(v);
    // Any 15 digits survive the way through a normal double, so rounding to 15 finds every shorter form too.
    for (int n = magnitude < std::numeric_limits<double>::min() ? 1 : 15; n < 17; ++n) {
        std::string text = general(rounded(d, n), 16);
        if (nearest(text) == magnitude) return signedText(v, text);
        // Above a power of two the doubles lie twice as far apart as below it, so the next number up can read back
        // where the nearest one, below, doesn't.
        const auto count = static_cast<std::size_t>(n);
        if (count >= d.digits.size()) continue;
        text = general(cut(d, count, true), 16);
        if (nearest(text) == magnitude) return signedText(v, text);
    }
    return signedText(v, general(rounded(d, 17), 16));
}

std::string hex(std::uint64_t v, int minDigits) {
    char digits[16];
    const char* end = std::to_chars(std::begin(digits), std::end(digits), v, 16).ptr;
    std::string out(digits, static_cast<std::size_t>(end - digits));
    if (minDigits > 0 && out.size() < static_cast<std::size_t>(minDigits)) {
        out.insert(0, static_cast<std::size_t>(minDigits) - out.size(), '0');
    }
    return out;
}

std::int64_t toInt64(double v) {
    constexpr double kLimit = 9223372036854775808.0;       // 2^63; the largest int64 itself is no double
    if (std::isnan(v)) return 0;
    if (v >= kLimit) return std::numeric_limits<std::int64_t>::max();
    if (v < -kLimit) return std::numeric_limits<std::int64_t>::min();
    return static_cast<std::int64_t>(v);
}

std::int32_t clampToInt32(std::int64_t v) {
    return static_cast<std::int32_t>(std::clamp<std::int64_t>(v, std::numeric_limits<std::int32_t>::min(),
                                                              std::numeric_limits<std::int32_t>::max()));
}
}
JL_END
