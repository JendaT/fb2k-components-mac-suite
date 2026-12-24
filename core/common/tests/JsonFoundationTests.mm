#import <Foundation/Foundation.h>
#include "common/Json.h"
#include "common/Text.h"
#include "common/tests/Check.h"
#include "common/tests/JsonCases.h"
#include "common/tests/TextSamples.h"
#include <cmath>
#include <cstring>

using namespace jl;
using Keys = JsonWriteOptions::Keys;

namespace {
NSString* foundation(std::string_view s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
}
id read(std::string_view s) {
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:s.data() length:s.size()] options:0 error:nil];
}
std::string written(id value, NSJSONWritingOptions options = 0) {
    @try {
        NSData* const data = [NSJSONSerialization dataWithJSONObject:value options:options error:nil];
        return std::string(static_cast<const char*>(data.bytes), data.length);
    } @catch (NSException*) {
        return "exception";
    }
}

// Foundation gives up on a number with an exponent if it has more than 17 digits and doesn't fit its decimals, or if
// the exponent itself is long.
bool hasLongNumber(std::string_view s) {
    const auto isDigit = [](char c) { return c >= '0' && c <= '9'; };
    for (std::size_t e = s.find_first_of("eE"); e != std::string_view::npos; e = s.find_first_of("eE", e + 1)) {
        std::size_t before = 0, after = 0;
        for (std::size_t i = e; i > 0 && (isDigit(s[i - 1]) || s[i - 1] == '.'); --i) before += s[i - 1] != '.';
        std::size_t i = e + 1;
        if (i < s.size() && (s[i] == '-' || s[i] == '+')) ++i;
        for (; i < s.size() && isDigit(s[i]); ++i) ++after;
        if (after && (before > 17 || after > 3)) return true;
    }
    return false;
}

bool sameValue(id a, const Json& b) {
    if (a == NSNull.null) return b.isNull();
    if ([a isKindOfClass:NSString.class]) return b.asString() && [a isEqualToString:foundation(*b.asString())];
    if ([a isKindOfClass:NSNumber.class]) {
        if (CFGetTypeID((__bridge CFTypeRef)a) == CFBooleanGetTypeID()) return b.asBool() == static_cast<bool>([a boolValue]);
        if ([a isKindOfClass:NSDecimalNumber.class]) {
            return b.type() == Json::Type::Double && b.numberString() == std::string([a stringValue].UTF8String);
        }
        if (std::strcmp([a objCType], "d") == 0) {
            return b.type() == Json::Type::Double && *b.asDouble() == [a doubleValue] && b.numberString() == std::string([a stringValue].UTF8String);
        }
        return b.type() != Json::Type::Double && b.numberAsInt() == [a longLongValue] && b.numberString() == std::string([a stringValue].UTF8String);
    }
    if ([a isKindOfClass:NSArray.class]) {
        if (!b.asArray() || b.asArray()->size() != [a count]) return false;
        for (NSUInteger i = 0; i < [a count]; ++i) if (!sameValue(a[i], (*b.asArray())[i])) return false;
        return true;
    }
    if (!b.asObject() || b.asObject()->size() != [a count]) return false;
    for (const auto& m : *b.asObject()) {
        const id value = a[foundation(m.key)];
        if (!value || !sameValue(value, m.value)) return false;
    }
    return true;
}

class Documents {
public:
    explicit Documents(std::uint64_t seed) : random(seed) {}
    test::TextSamples random;

    double real() {
        switch (random.below(4)) {
        case 0: return random.below(100000) / 10.0;
        case 1: return -static_cast<double>(random.below(1000));
        case 2: return std::ldexp(static_cast<double>(random.below(1u << 31)), static_cast<int>(random.below(1900)) - 1000);
        default: return random.below(1u << 31) / 7919.0;
        }
    }
    std::string string() {
        std::u32string s = random.text();
        if (random.below(3) == 0) s.insert(s.begin(), static_cast<char32_t>(random.below(128)));
        if (!s.empty() && s[0] == 0xFEFF) s.erase(0, 1);       // Foundation drops it at the start of a string
        return test::TextSamples::utf8(s);
    }
    // The same value for both.
    std::pair<id, Json> value(int depth) {
        switch (random.below(depth > 3 ? 6 : 9)) {
        case 0: return {NSNull.null, Json()};
        case 1: return {@YES, Json::boolean(true)};
        case 2: {
            const auto v = static_cast<std::int64_t>(random.below(UINT32_MAX)) * (random.below(2) ? 1 : -2147483647LL);
            return {@(v), Json::integer(v)};
        }
        case 3: {
            const double v = real();
            return {@(v), Json::number(v)};
        }
        case 4: case 5: {
            const std::string s = string();
            return {foundation(s), Json::string(s)};
        }
        case 6: {
            NSMutableArray* const a = [NSMutableArray array];
            Json b = Json::array();
            for (std::uint32_t n = random.below(5); n; --n) {
                auto [x, y] = value(depth + 1);
                [a addObject:x];
                b.push(std::move(y));
            }
            return {a, std::move(b)};
        }
        default: return object(depth);
        }
    }
    std::pair<id, Json> object(int depth) {
        NSMutableDictionary* const a = [NSMutableDictionary dictionary];
        Json b = Json::object();
        for (std::uint32_t n = random.below(6); n; --n) {
            std::string key;
            for (std::uint32_t k = 1 + random.below(6); k; --k) key += "abcXYZ_0129 -./"[random.below(15)];
            auto [x, y] = value(depth + 1);
            a[foundation(key)] = x;
            b.set(key, std::move(y));
        }
        return {a, std::move(b)};
    }
};

std::string only(std::string_view characters, test::TextSamples& random, std::uint32_t most) {
    const std::u16string all = text::toUtf16(characters).value_or(std::u16string());
    std::u16string out;
    for (std::uint32_t n = 1 + random.below(most); n; --n) out += all[random.below(static_cast<std::uint32_t>(all.size()))];
    return text::fromUtf16(out);
}
// How many of <pairs> pairs of keys Foundation puts in another order.
int misplaced(std::string_view characters, int pairs, std::uint64_t seed) {
    test::TextSamples random(seed);
    int wrong = 0;
    for (int i = 0; i < pairs; ++i) @autoreleasepool {
        const std::string a = only(characters, random, 6), b = only(characters, random, 6);
        if (a == b) continue;
        const Json ours = Json::object({{a, Json()}, {b, Json()}});
        NSDictionary* const theirs = @{foundation(a): NSNull.null, foundation(b): NSNull.null};
        if (writeJson(ours, {Keys::Apple}) != written(theirs, NSJSONWritingSortedKeys)) ++wrong;
    }
    return wrong;
}
}

TEST(recordedCasesStillHold) {
    for (const test::JsonCase& c : test::kJsonTexts) {
        const id value = read(c.text);
        CHECK_EQ(value ? written(value) : std::string(), c.written);
    }
    for (const test::JsonNumber& c : test::kJsonNumbers) {
        const id value = read("[" + std::string(c.text) + "]");
        CHECK_EQ(written(value), "[" + std::string(c.written) + "]");
        CHECK_EQ(std::string([value[0] stringValue].UTF8String), c.string);
        CHECK_EQ([value[0] longLongValue], c.integer);
    }
    for (const test::JsonNumber& c : test::kJsonDecimals) {
        const id value = read("[" + std::string(c.text) + "]");
        CHECK([value[0] isKindOfClass:NSDecimalNumber.class]);
        CHECK_EQ(written(value), "[" + std::string(c.written) + "]");
        CHECK_EQ(std::string([value[0] stringValue].UTF8String), c.string);
    }
    NSMutableDictionary* const keys = [NSMutableDictionary dictionary];
    Json::Object members;
    for (const auto key : test::kJsonSortedKeys) {
        keys[foundation(key)] = NSNull.null;
        members.push_back({std::string(key), Json()});
    }
    CHECK_EQ(written(keys, NSJSONWritingSortedKeys), writeJson(Json::object(members)));
}

TEST(decimalsAreWrittenAsDecimalNumbers) {
    test::TextSamples random(21);
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        const int decimals = static_cast<int>(random.below(4));
        const double v = (random.below(2) ? 1 : -1) * std::ldexp(static_cast<double>(random.below(1u << 31)), -static_cast<int>(random.below(36)));
        NSString* const text = [NSString stringWithFormat:@"%.*f", decimals, v];
        NSDecimalNumber* const theirs = [NSDecimalNumber decimalNumberWithString:text locale:@{NSLocaleDecimalSeparator: @"."}];
        CHECK_EQ("[" + writeJson(Json::decimal(v, decimals)) + "]", written(@[theirs]));
    }
}

TEST(extremeExponents) {
    for (const char* s : {"e-128", "e-129", "e127", "e128"}) {
        const std::string text = "[123456789012345678" + std::string(s) + "]";
        const id theirs = read(text);
        const auto ours = parseJson(text);
        CHECK(static_cast<bool>(ours));
        // Where Foundation refuses, ours is a double.
        if (theirs) CHECK(sameValue(theirs, ours.value()));
        else CHECK(ours && ours.value().asArray()->front().numberString().value_or("").find('e') != std::string::npos);
    }
}

TEST(theDepthLimitIsFoundations) {
    for (const std::size_t depth : {512, 513, 514}) {
        for (const char* inside : {"", "1"}) {
            const std::string s = std::string(depth, '[') + inside + std::string(depth, ']');
            CHECK_EQ(static_cast<bool>(parseJson(s)), read(s) != nil);
        }
    }
}

TEST(randomDocumentsAreWrittenTheSame) {
    for (std::uint64_t seed = 1; seed <= 20000; ++seed) @autoreleasepool {
        Documents documents(seed);
        const auto [theirs, ours] = documents.object(0);
        const bool pretty = seed % 2, plainSlashes = seed % 3 == 0;
        const NSJSONWritingOptions options = NSJSONWritingSortedKeys | (pretty ? NSJSONWritingPrettyPrinted : 0)
            | (plainSlashes ? NSJSONWritingWithoutEscapingSlashes : 0);
        const std::string text = written(theirs, options);
        const JsonWriteOptions same{Keys::Apple, pretty, !plainSlashes};
        CHECK_EQ(writeJson(ours, same), text);
        const auto again = parseJson(text);
        CHECK(again && sameValue(read(text), again.value()));
        if (again) CHECK_EQ(writeJson(again.value(), same), text);
    }
}

TEST(randomDamageIsJudgedTheSame) {
    int accepted = 0;
    for (std::uint64_t seed = 1; seed <= 60000; ++seed) @autoreleasepool {
        Documents documents(seed);
        std::string s = written(documents.object(2).first, seed % 2 ? NSJSONWritingPrettyPrinted : 0);
        test::TextSamples& random = documents.random;
        const std::size_t at = random.below(static_cast<std::uint32_t>(s.size()));
        static constexpr char kPieces[] = "\"\\[]{},:-+0123.eEutfn \n\t/";
        switch (random.below(3)) {
        case 0: s.erase(at, 1); break;
        case 1: s.insert(at, 1, kPieces[random.below(sizeof kPieces - 1)]); break;
        default: s[at] = kPieces[random.below(sizeof kPieces - 1)];
        }
        const id theirs = read(s);
        const auto ours = parseJson(s);
        // Foundation reads -1e400 as minus infinity, and the byte A9 alone, otherwise invalid UTF-8, as U+FFFD.
        if (static_cast<bool>(ours) != (theirs != nil) || (ours && !sameValue(theirs, ours.value()))) {
            const bool known = theirs ? !ours && (written(theirs) == "exception" || (s.find('\xA9') != std::string::npos && !text::isValidUtf8(s))) : hasLongNumber(s);
            if (!known) CHECK_EQ(std::string(ours ? "read" : "refused") + (theirs ? ", Foundation reads" : ", Foundation refuses"), s);
        }
        if (ours) ++accepted;
    }
    CHECK(accepted > 5000);
}

TEST(keyOrder) {
    std::string printable;
    for (char c = ' '; c < 127; ++c) printable += c;
    CHECK_EQ(misplaced(printable, 60000, 1), 0);
    CHECK_EQ(misplaced("abcXYZ_0129 -.", 60000, 2), 0);
    CHECK_EQ(misplaced("0123aAbB", 60000, 3), 0);
    CHECK_EQ(misplaced("aAáÁbcčČdďeéěřŘšžŽ019_ -", 30000, 4), 0);
    CHECK_EQ(misplaced("aábcčdďeéěfghiíjklmnňoópqrřsštťuúůvwxyýzžAÁČĎĚŇŘŠŤŮŽ01", 30000, 10), 0);
    CHECK_EQ(misplaced("абвгдАБВйЙёЁяЯ1a_", 30000, 5), 0);
    CHECK_EQ(misplaced("אבגדحخ1a", 30000, 6), 0);
    CHECK_EQ(misplaced("一二中国音楽あいアイがガン가나다한글1a", 30000, 7), 0);
    // Foundation compares a few of these letters in ways that aren't worth copying.
    CHECK(misplaced("aAbdDđĐlłŁoøØöÖsßtþÞæÆœ01äåñ", 30000, 8) < 100);
    CHECK(misplaced("aąbcćdeęfghijklłmnńoópqrsśtuvwxyzźżĄĆĘŁŃŚŹŻ01", 30000, 11) < 30);
    CHECK(misplaced("αΑβγάΆωΩ1a", 30000, 9) < 200);
}
