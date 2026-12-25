#include "common/Numbers.h"
#include "common/Codec.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <bit>
#include <limits>
#include <random>

using namespace jl;

namespace {
constexpr double kInf = std::numeric_limits<double>::infinity();
constexpr double kNan = std::numeric_limits<double>::quiet_NaN();
constexpr std::int64_t kMax = std::numeric_limits<std::int64_t>::max();
constexpr std::int64_t kMin = std::numeric_limits<std::int64_t>::min();

bool same(double a, double b) { return std::bit_cast<std::uint64_t>(a) == std::bit_cast<std::uint64_t>(b); }

void add(Fnv1a64& hash, const std::string& text) {
    hash.add(ByteView(reinterpret_cast<const std::uint8_t*>(text.data()), text.size()));
    hash.add(std::uint64_t{0});
}

// The sum of two numbers written with a point and the same number of decimals.
std::string sum(std::string a, std::string b) {
    const std::size_t size = std::max(a.size(), b.size()) + 1;
    a.insert(0, size - a.size(), '0');
    b.insert(0, size - b.size(), '0');
    int carry = 0;
    for (std::size_t i = size; i-- > 0;) {
        if (a[i] == '.') continue;
        const int digit = a[i] - '0' + b[i] - '0' + carry;
        a[i] = static_cast<char>('0' + digit % 10);
        carry = digit / 10;
    }
    return a;
}
}

TEST(parseIntTakesAllOrNothing) {
    CHECK_EQ(num::parseInt("0").value_or(-1), 0);
    CHECK_EQ(num::parseInt("-17").value_or(0), -17);
    CHECK_EQ(num::parseInt("007").value_or(0), 7);
    CHECK_EQ(num::parseInt("9223372036854775807").value_or(0), kMax);
    CHECK_EQ(num::parseInt("-9223372036854775808").value_or(0), kMin);
    CHECK_EQ(num::parseInt("fF", 16).value_or(0), 255);
    CHECK_EQ(num::parseInt("-101", 2).value_or(0), -5);
    for (const char* s : {"", "-", "+1", " 1", "1 ", "1.0", "1a", "--1", "0x10", "9223372036854775808",
                          "-9223372036854775809"}) CHECK(!num::parseInt(s));
    CHECK(!num::parseInt("0x10", 16));
    CHECK(!num::parseInt("12", 2));
    CHECK(!num::parseInt("1", 1));
    CHECK(!num::parseInt("1", 37));
}

TEST(parseUIntTakesAllOrNothing) {
    CHECK_EQ(num::parseUInt("18446744073709551615").value_or(0), std::numeric_limits<std::uint64_t>::max());
    CHECK_EQ(num::parseUInt("cbf29ce484222325", 16).value_or(0), 14695981039346656037ull);
    for (const char* s : {"", "-1", "-0", "+1", "18446744073709551616"}) CHECK(!num::parseUInt(s));
}

TEST(parseDoubleTakesAllOrNothing) {
    const std::pair<const char*, double> good[] = {
        {"0", 0.0}, {"-0", -0.0}, {"1", 1.0}, {"-1.5", -1.5}, {".5", 0.5}, {"5.", 5.0}, {"1e3", 1000.0}, {"1E+3", 1000.0},
        {"25e-2", 0.25}, {"0.1", 0.1}, {"1e23", 1e23}, {"1e-400", 0.0}, {"-1e-400", -0.0}, {"5e-324", 5e-324},
        {"0e99999999999999999999", 0.0}, {"1e-99999999999999999999", 0.0}, {"1.7976931348623157e308", 1.7976931348623157e308},
        {"9007199254740993", 9007199254740992.0}};
    for (const auto& [text, value] : good) {
        const auto v = num::parseDouble(text);
        CHECK(v && same(*v, value));
    }
    for (const char* s : {"", "-", ".", "-.", "+1", " 1", "1 ", "1,5", "1.5.5", "e5", "1e", "1e+", "1e 5", "inf", "nan", "-inf",
                          "NaN", "infinity", "0x10", "0x1p3", "1d3", "1e400", "-1e400", "1e99999999999999999999",
                          "1.7976931348623159e308"}) CHECK(!num::parseDouble(s));
    CHECK(!num::parseDouble(std::string_view("1\0", 2)));
    CHECK_EQ(num::parseDouble(std::string_view("12345", 2)).value_or(0), 12.0);
}

TEST(leadingIntReadsAPrefix) {
    const std::pair<const char*, std::int64_t> cases[] = {
        {"", 0}, {"12abc", 12}, {"1.9", 1}, {"1e3", 1}, {"1,234", 1}, {" \t 7", 7}, {"\n7", 0}, {"+5", 5}, {"-5", -5},
        {"- 5", -5}, {"+ 5", 5}, {"+-5", 0}, {"--5", 0}, {"abc", 0}, {"0x10", 0}, {"-", 0},
        {"\xC2\xA0" "5", 5}, {"\xE2\x80\x8B" "5", 5}, {"5\xC3\xA9", 5}, {"\xC3\xA9" "5", 0},
        {"\xEF\xBC\x91\xEF\xBC\x92", 12}, {"\xD9\xA1" "2", 12}, {"4\xF0\x9F\x98\x80", 4}, {"4\xC3", 4}, {"\xFF" "4", 0},
        {"9223372036854775807", kMax}, {"9223372036854775808", kMax}, {"99999999999999999999999", kMax},
        {"-9223372036854775808", kMin}, {"-9223372036854775809", kMin}, {"-99999999999999999999999", kMin}};
    for (const auto& [text, value] : cases) CHECK_EQ(num::leadingInt(text), value);
    CHECK_EQ(num::leadingInt(std::string_view("1\0" "2", 3)), 1);
    CHECK_EQ(num::leadingInt(std::string_view("\0" "2", 2)), 0);
}

TEST(leadingDoubleReadsAPrefix) {
    const std::pair<const char*, double> cases[] = {
        {"", 0.0}, {"1.5 dB", 1.5}, {"-6.02dB", -6.02}, {"+3", 3.0}, {" \t.5", 0.5}, {"\n5", 0.0}, {"- 5", 0.0}, {"1,5", 1.0},
        {"1.5.5", 1.5}, {"1e", 1.0}, {"1e+", 1.0}, {"1e+2", 100.0}, {"1E-2", 0.01}, {"1.e2", 100.0}, {"-.", 0.0}, {"-0", -0.0},
        {"nan", 0.0}, {"inf", 0.0}, {"0x10", 0.0}, {"1e400", kInf}, {"-1e400", -kInf}, {"1e-400", 0.0}, {"-1e-400", -0.0},
        {"1e99999999999999999999", kInf}, {"0e99999999999999999999", 0.0}, {"2.4703282292062327e-324", 0.0},
        {"2.4703282292062328e-324", 5e-324}, {"\xEF\xBC\x91.\xEF\xBC\x95", 1.5}, {"1e\xD9\xA2", 100.0}};
    for (const auto& [text, value] : cases) {
        const double got = num::leadingDouble(text);
        if (!same(got, value)) CHECK_EQ(std::string(text) + " is " + num::shortest(got), num::shortest(value));
        CHECK(same(got, value));
    }
}

TEST(fixedRoundsTheExactValue) {
    const struct { double value; int decimals; const char* text; } cases[] = {
        {0.5, 0, "0"}, {1.5, 0, "2"}, {2.5, 0, "2"}, {-0.5, 0, "-0"}, {-1.5, 0, "-2"}, {9.5, 0, "10"}, {0.51, 0, "1"},
        {0.125, 2, "0.12"}, {0.375, 2, "0.38"}, {62.25, 1, "62.2"}, {62.75, 1, "62.8"}, {0.25, 1, "0.2"}, {0.75, 1, "0.8"},
        {1.005, 2, "1.00"}, {2.675, 2, "2.67"}, {0.05, 1, "0.1"}, {0.15, 1, "0.1"}, {0.35, 1, "0.3"}, {0.45, 1, "0.5"},
        {0.0, 0, "0"}, {0.0, 2, "0.00"}, {-0.0, 2, "-0.00"}, {-0.001, 2, "-0.00"}, {0.001, 2, "0.00"}, {0.009, 2, "0.01"},
        {99.995, 2, "100.00"}, {999.96, 1, "1000.0"}, {0.05, 0, "0"}, {120.0, 0, "120"}, {1200.0, 1, "1200.0"},
        {1e22, 0, "10000000000000000000000"}, {1e23, 1, "99999999999999991611392.0"}, {0.1, 20, "0.10000000000000000555"},
        {5e-324, 3, "0.000"}, {1.0 / 3, -1, "0.333333"}, {kNan, 2, "nan"}, {-kNan, 2, "nan"}, {kInf, 2, "inf"}, {-kInf, 0, "-inf"}};
    for (const auto& c : cases) CHECK_EQ(num::fixed(c.value, c.decimals), c.text);
    const std::string smallest = num::fixed(5e-324, 1074);
    CHECK_EQ(smallest.size(), 1076);
    CHECK_EQ(smallest.substr(1070), "265625");
}

TEST(significantIsLikeG) {
    const struct { double value; int digits; const char* text; } cases[] = {
        {0.0, 6, "0"}, {-0.0, 6, "-0"}, {100.0, 6, "100"}, {1000000.0, 6, "1e+06"}, {999999.5, 6, "1e+06"}, {123456.5, 6, "123456"},
        {123457.5, 6, "123458"}, {0.0001, 6, "0.0001"}, {0.00001, 6, "1e-05"}, {0.000099999999, 6, "0.0001"}, {2.5, 1, "2"},
        {3.5, 1, "4"}, {25.0, 1, "2e+01"}, {1.5, 0, "2"}, {1.23456789, -1, "1.23457"}, {31.5, 6, "31.5"}, {1e300, 17,
        "1.0000000000000001e+300"}, {0.1, 17, "0.10000000000000001"}, {2412.3, 17, "2412.3000000000002"}, {32.0, 17, "32"},
        {5e-324, 3, "4.94e-324"}, {0.5, 60, "0.5"}, {0.1, 60, "0.1000000000000000055511151231257827021181583404541015625"},
        {kNan, 3, "nan"}, {-kInf, 3, "-inf"}};
    for (const auto& c : cases) CHECK_EQ(num::significant(c.value, c.digits), c.text);
}

TEST(shortestReadsBack) {
    const std::pair<double, const char*> cases[] = {
        {0.0, "0"}, {-0.0, "-0"}, {0.1, "0.1"}, {-0.3, "-0.3"}, {0.1 + 0.2, "0.30000000000000004"}, {100.0, "100"}, {1e15, "1000000000000000"},
        {1e16, "1e+16"}, {1e23, "1e+23"}, {1e-5, "1e-05"}, {0.0001, "0.0001"}, {5e-324, "5e-324"}, {1e-323, "1e-323"},
        {2.2250738585072014e-308, "2.2250738585072014e-308"}, {1.7976931348623157e308, "1.7976931348623157e+308"},
        {9007199254740992.0, "9007199254740992"}, {5.684341886080802e-14, "5.684341886080802e-14"}, {kNan, "nan"}, {kInf, "inf"}, {-kInf, "-inf"}};
    for (const auto& [value, text] : cases) CHECK_EQ(num::shortest(value), text);
}

// Halfway between two doubles, and a hair to either side: needs every digit, and a parser that keeps them all.
TEST(readingIsExact) {
    std::mt19937_64 random(7);
    for (int i = 0; i < 3000; ++i) {
        // Exponents from the subnormal ones to 2^40: with more, the middle has no digit after the point.
        const std::uint64_t bits = (random() & ((1ull << 52) - 1)) | (random() % 1063) << 52;
        const double low = std::bit_cast<double>(bits), high = std::bit_cast<double>(bits + 1);
        const std::uint64_t exponent = std::max<std::uint64_t>(bits >> 52, 1);
        // One digit more than the last bit has: half of it is 5 at that place times a power of two of tenths.
        const int decimals = static_cast<int>(1075 - exponent) + 1;
        const double step = high - low;
        std::string half = num::fixed(step, decimals);     // the step, then divided by two
        int rest = 0;
        for (char& c : half) {
            if (c == '.') continue;
            const int digit = rest * 10 + (c - '0');
            c = static_cast<char>('0' + digit / 2);
            rest = digit % 2;
        }
        CHECK_EQ(rest, 0);
        const std::string middle = sum(num::fixed(low, decimals), half);
        std::string below = middle;
        std::size_t at = below.size();
        while (below[--at] == '0' || below[at] == '.') if (below[at] == '0') below[at] = '9';
        --below[at];
        CHECK(same(num::leadingDouble(middle), bits & 1 ? high : low));
        CHECK(same(num::leadingDouble(middle + "0001"), high));
        CHECK(same(num::leadingDouble(below + "9999"), low));
        CHECK(same(num::leadingDouble(num::fixed(low, decimals)), low));
    }
}

// NumbersMacTests.mm gets the same sums from what Foundation prints and reads.
TEST(sameTextOnEveryPlatform) {
    std::mt19937_64 random(20261224);
    Fnv1a64 printed, read, shortest;
    for (int i = 0; i < 60000; ++i) {
        const std::uint64_t bits = random();
        const int kind = i % 4, count = static_cast<int>(random() % 20);
        double v = std::bit_cast<double>(bits);
        if (kind == 1) v = static_cast<double>(static_cast<std::int64_t>(bits) >> 40) / 64;      // many ties
        if (kind == 2) v = static_cast<double>(static_cast<std::int64_t>(bits) >> 34) / 1000;
        if (kind == 3) v = static_cast<double>(bits >> 11) / 9007199254740992.0;
        add(printed, num::fixed(v, count % 7));
        add(printed, num::significant(v, count));
        const std::string text = num::shortest(v);
        add(shortest, text);
        if (v == v) CHECK(same(num::leadingDouble(text), v));
        std::string digits = std::to_string(random());
        digits += std::to_string(random());         // apart: the order within one expression is the compiler's choice
        digits.insert(random() % digits.size(), 1, '.');
        digits += "e" + std::to_string(static_cast<int>(random() % 700) - 350);
        read.add(std::bit_cast<std::uint64_t>(num::leadingDouble(digits)));
    }
    CHECK_EQ(num::hex(printed.state, 16), "54c957f87ac6dd84");
    CHECK_EQ(num::hex(read.state, 16), "43e7a2b356ed8288");
    CHECK_EQ(num::hex(shortest.state, 16), "2e075665985b7c32");
}

TEST(hexPads) {
    CHECK_EQ(num::hex(0), "0");
    CHECK_EQ(num::hex(0, 4), "0000");
    CHECK_EQ(num::hex(0xABCDEF), "abcdef");
    CHECK_EQ(num::hex(0xABC, 2), "abc");
    CHECK_EQ(num::hex(0xABC, 16), "0000000000000abc");
    CHECK_EQ(num::hex(std::numeric_limits<std::uint64_t>::max(), -1), "ffffffffffffffff");
}

TEST(toInt64Saturates) {
    CHECK_EQ(num::toInt64(1.9), 1);
    CHECK_EQ(num::toInt64(-1.9), -1);
    CHECK_EQ(num::toInt64(kNan), 0);
    CHECK_EQ(num::toInt64(kInf), kMax);
    CHECK_EQ(num::toInt64(-kInf), kMin);
    CHECK_EQ(num::toInt64(9223372036854775808.0), kMax);
    CHECK_EQ(num::toInt64(9223372036854774784.0), 9223372036854774784);
    CHECK_EQ(num::toInt64(-9223372036854775808.0), kMin);
    CHECK_EQ(num::toInt64(-1e300), kMin);
}

TEST(clampToInt32Saturates) {
    CHECK_EQ(num::clampToInt32(5), 5);
    CHECK_EQ(num::clampToInt32(2147483647), 2147483647);
    CHECK_EQ(num::clampToInt32(2147483648), 2147483647);
    CHECK_EQ(num::clampToInt32(kMin), std::numeric_limits<std::int32_t>::min());
}

TEST(digitsOfAnyScript) {
    CHECK(num::isDecimalDigit('0') && num::isDecimalDigit('9') && num::isDecimalDigit(0xFF19) && num::isDecimalDigit(0x1D7FF));
    CHECK(!num::isDecimalDigit('/') && !num::isDecimalDigit(':') && !num::isDecimalDigit(0xB2) && !num::isDecimalDigit(0x1D800) && !num::isDecimalDigit(0));
    CHECK(num::areDecimalDigits("0123456789") && num::areDecimalDigits("\u0661\uFF12\U0001D7CE"));
    for (const char* no : {"", "1a", "1 ", "-1", "1\u0301", "1\xFF"}) CHECK(!num::areDecimalDigits(no));
}
