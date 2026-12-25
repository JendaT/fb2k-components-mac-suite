#import <Foundation/Foundation.h>
#include "common/Codec.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <bit>
#include <clocale>
#include <cmath>
#include <random>

using namespace jl;

namespace {
bool same(double a, double b) { return std::bit_cast<std::uint64_t>(a) == std::bit_cast<std::uint64_t>(b); }

void add(Fnv1a64& hash, const std::string& text) {
    hash.add(ByteView(reinterpret_cast<const std::uint8_t*>(text.data()), text.size()));
    hash.add(std::uint64_t{0});
}

// v in scientific notation with this many digits, and the last of them moved by step.
std::string scientific(double v, int digits, int step) {
    NSString* nearest = [NSString stringWithFormat:@"%.*e", digits - 1, v];
    if (!step) return nearest.UTF8String;
    const NSRange e = [nearest rangeOfString:@"e"];
    NSDecimalNumber* unit = [NSDecimalNumber decimalNumberWithMantissa:1 exponent:static_cast<short>(1 - digits) isNegative:step < 0];
    NSDecimalNumber* moved = [[NSDecimalNumber decimalNumberWithString:[nearest substringToIndex:e.location]] decimalNumberByAdding:unit];
    return [moved.stringValue stringByAppendingString:[nearest substringFromIndex:e.location]].UTF8String;
}
}

// The same values, in the same order, as sameTextOnEveryPlatform in NumbersTests.cpp.
TEST(foundationGivesTheRecordedSums) {
    std::mt19937_64 random(20261224);
    Fnv1a64 printed, read;
    for (int i = 0; i < 60000; ++i) @autoreleasepool {
        const std::uint64_t bits = random();
        const int kind = i % 4, count = static_cast<int>(random() % 20);
        double v = std::bit_cast<double>(bits);
        if (kind == 1) v = static_cast<double>(static_cast<std::int64_t>(bits) >> 40) / 64;
        if (kind == 2) v = static_cast<double>(static_cast<std::int64_t>(bits) >> 34) / 1000;
        if (kind == 3) v = static_cast<double>(bits >> 11) / 9007199254740992.0;
        const std::string fixed = [NSString stringWithFormat:@"%.*f", count % 7, v].UTF8String;
        const std::string significant = [NSString stringWithFormat:@"%.*g", count, v].UTF8String;
        CHECK_EQ(num::fixed(v, count % 7), fixed);
        CHECK_EQ(num::significant(v, count), significant);
        add(printed, fixed);
        add(printed, significant);
        std::string digits = std::to_string(random());
        digits += std::to_string(random());         // apart: the order within one expression is the compiler's choice
        digits.insert(random() % digits.size(), 1, '.');
        digits += "e" + std::to_string(static_cast<int>(random() % 700) - 350);
        const double value = @(digits.c_str()).doubleValue;
        CHECK(same(num::leadingDouble(digits), value));
        read.add(std::bit_cast<std::uint64_t>(value));
    }
    CHECK_EQ(num::hex(printed.state, 16), "54c957f87ac6dd84");
    CHECK_EQ(num::hex(read.state, 16), "43e7a2b356ed8288");
}

TEST(longFormats) {
    std::mt19937_64 random(3);
    for (int i = 0; i < 3000; ++i) @autoreleasepool {
        const double v = std::bit_cast<double>(random());
        const int count = static_cast<int>(random() % 400);
        CHECK_EQ(num::fixed(v, count), [NSString stringWithFormat:@"%.*f", count, v].UTF8String);
        CHECK_EQ(num::significant(v, count), [NSString stringWithFormat:@"%.*g", count, v].UTF8String);
    }
}

// Without U+FEFF: making the NSString already drops one at the start.
TEST(numbersInText) {
    const char* const pieces[] = {"0", "1", "5", "9", "7", "3", "12", "922337203685477580", "000", ".", ".", "e", "E", "+", "-", "-", " ", "\t",
                                  "\n", "\r", ",", "x", "\u00A0", "\u200B", "\u2009", "\u3000", "\u0661", "\u0669", "\uFF15", "\u0967",
                                  "\u00E9", "\u2212", "\u066B", "\U0001F600", "\U0001D7D7", "inf", "nan"};
    std::mt19937_64 random(11);
    for (int i = 0; i < 300000; ++i) @autoreleasepool {
        std::string text;
        for (std::uint64_t n = random() % 9; n > 0; --n) text += pieces[random() % std::size(pieces)];
        NSString* s = @(text.c_str());
        CHECK_EQ(num::leadingInt(text), s.integerValue);
        const double expected = s.doubleValue;
        if (!same(num::leadingDouble(text), expected)) CHECK_EQ(text + " " + num::shortest(num::leadingDouble(text)), num::shortest(expected));
    }
}

// Every character before, inside and after a number. Digits that later versions of Unicode add may differ.
TEST(everyCharacterInText) {
    for (unsigned c = 1; c < 0x10000; ++c) @autoreleasepool {
        if (c >= 0xD800 && c < 0xE000) continue;
        const unichar u = static_cast<unichar>(c);
        NSString* one = [NSString stringWithCharacters:&u length:1];
        for (NSString* format in @[ @"%@7", @"-%@7", @"1%@7", @"1e%@" ]) {
            NSString* s = [format stringByReplacingOccurrencesOfString:@"%@" withString:one];
            const std::string text = s.UTF8String;
            CHECK_EQ(num::leadingInt(text), s.integerValue);
            CHECK_EQ(num::leadingDouble(text), s.doubleValue);
        }
    }
}

TEST(shortestIsTheShortest) {
    std::mt19937_64 random(5);
    const auto check = [](double v) {
        @autoreleasepool {
            const std::string text = num::shortest(v);
            CHECK(same(strtod(text.c_str(), nullptr), v));
            std::string digits;
            for (const char c : text.substr(0, text.find('e'))) if (c != '.') digits += c;
            digits.erase(0, digits.find_first_not_of('0'));
            while (digits.back() == '0') digits.pop_back();
            const int count = static_cast<int>(digits.size());
            CHECK(count <= 17);
            std::string nearest = scientific(v, count, 0);
            if (strtod(nearest.c_str(), nullptr) == v) {
                nearest.erase(nearest.find('e'));
                nearest.erase(std::remove(nearest.begin(), nearest.end(), '.'), nearest.end());
                CHECK_EQ(digits, nearest);
            }
            for (int step = -1; count > 1 && step <= 1; ++step) CHECK(strtod(scientific(v, count - 1, step).c_str(), nullptr) != v);
        }
    };
    for (int i = 0; i < 30000; ++i) {
        const double v = std::fabs(std::bit_cast<double>(random()));
        if (std::isfinite(v)) check(v);
        check(static_cast<double>(random() % 10000000) / 1000 + 0.001);
    }
    for (int e = -1074; e < 1024; ++e) check(std::ldexp(1.0, e));
    for (std::uint64_t bits = 1; bits < 3000; ++bits) check(std::bit_cast<double>(bits));
}

// What saved files hold: shortest differs from both, as in 1e23.
TEST(foundationsOwnTextForNumbers) {
    const auto check = [](double v) {
        @autoreleasepool {
            CHECK_EQ(num::significant(v, 16), @(v).stringValue.UTF8String);
            NSData* json = [NSJSONSerialization dataWithJSONObject:@[ @(v) ] options:0 error:nil];
            CHECK_EQ("[" + num::significant(v, 17) + "]", std::string(static_cast<const char*>(json.bytes), json.length));
        }
    };
    for (const double v : {0.0, -0.0, 0.1, 0.1 + 0.2, 1.0, -100.0, 1e15, 1e16, 1e17, 1e23, 1e-5, 0.0001, 5e-324, 1.7976931348623157e308}) check(v);
    std::mt19937_64 random(6);
    for (int i = 0; i < 50000; ++i) {
        const double v = std::bit_cast<double>(random());
        if (std::isfinite(v)) check(v);
        check(static_cast<double>(static_cast<std::int64_t>(random()) >> 34) / 1000);
    }
    CHECK_EQ(num::shortest(1e23), "1e+23");
    CHECK_EQ(@(1e23).stringValue.UTF8String, std::string("9.999999999999999e+22"));
}

TEST(theLocaleDoesNotMatter) {
    CHECK(std::setlocale(LC_ALL, "de_DE.UTF-8") != nullptr);
    char text[16];
    std::snprintf(text, sizeof text, "%.1f", 1.5);
    CHECK_EQ(std::string(text), "1,5");                    // the C runtime does follow it
    CHECK_EQ(num::fixed(1234.5, 1), "1234.5");
    CHECK_EQ(num::significant(1.5, 3), "1.5");
    CHECK_EQ(num::shortest(0.1), "0.1");
    CHECK_EQ(num::parseDouble("1.5").value_or(0), 1.5);
    CHECK_EQ(num::leadingDouble("1.5"), 1.5);
    CHECK_EQ(num::leadingDouble("1,5"), 1.0);
    std::setlocale(LC_ALL, "C");
}

TEST(digitsAreThoseOfNSCharacterSet) {
    NSCharacterSet* const digits = NSCharacterSet.decimalDigitCharacterSet;
    int wrong = 0;
    for (char32_t c = 0; c < 0x110000; ++c) wrong += num::isDecimalDigit(c) != [digits longCharacterIsMember:c];
    CHECK_EQ(wrong, 0);
}
