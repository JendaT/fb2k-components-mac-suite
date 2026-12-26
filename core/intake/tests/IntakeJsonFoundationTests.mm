//
//  IntakeJsonFoundationTests.mm
//  foo_jl_intake
//
//  parseJsonValue against NSJSONSerialization, which read the CLI's replies
//  before: random JSON texts with faults in them, in every encoding. Not
//  compared: the numbers that IntakeJson.h names as different.
//

#import <Foundation/Foundation.h>

#include <random>

#include "intake/IntakeJson.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;

namespace {

id foundation(const std::string &text) {
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:text.data() length:text.size()] options:0 error:nil];
}

std::string bytesOf(NSString *s) {
    NSData *data = [s dataUsingEncoding:NSUTF8StringEncoding];
    return std::string(static_cast<const char *>(data.bytes), data.length);
}

bool same(id a, const Json &b) {
    if (a == nil || a == [NSNull null]) return b.isNull();
    if ([a isKindOfClass:[NSString class]]) return b.asString() != nullptr && *b.asString() == bytesOf(a);
    if ([a isKindOfClass:[NSNumber class]]) {
        if (CFGetTypeID((__bridge CFTypeRef)a) == CFBooleanGetTypeID()) return b.asBool() == static_cast<bool>([a boolValue]);
        const bool whole = ![a isKindOfClass:[NSDecimalNumber class]] && !CFNumberIsFloatType((__bridge CFNumberRef)a);
        if (whole != (b.type() == Json::Type::Int || b.type() == Json::Type::UInt)) return false;
        if (whole) return b.numberAsInt() == [a longLongValue];
        return b.asDouble() == [a doubleValue];
    }
    if ([a isKindOfClass:[NSArray class]]) {
        const Json::Array *list = b.asArray();
        if (list == nullptr || list->size() != [a count]) return false;
        for (size_t i = 0; i < list->size(); i++) {
            if (!same(a[i], (*list)[i])) return false;
        }
        return true;
    }
    const Json::Object *members = b.asObject();
    if (members == nullptr || members->size() != [a count]) return false;
    for (const Json::Member &m : *members) {
        NSString *key = [[NSString alloc] initWithBytes:m.key.data() length:m.key.size() encoding:NSUTF8StringEncoding];
        // -initWithBytes: drops a mark at the start.
        if (m.key.starts_with("\uFEFF")) key = [@"\uFEFF" stringByAppendingString:key];
        if (((NSDictionary *)a)[key] == nil || !same(a[key], m.value)) return false;
    }
    return true;
}

class Maker {
public:
    std::mt19937 random{20261225};

    size_t below(size_t n) { return random() % n; }

    std::string value(int depth) {
        static const std::vector<std::string> plain = {
            "null", "true", "false", "0", "-0", "1", "-1", "1.0", "0.5", "-0.0", "1e3", "1E-3", "0.93", "9223372036854775807",
            "9223372036854775808", "18446744073709551615", "-9223372036854775808", "18446744073709551616", "1e400",
            "01", "+1", "1.", "nul", "0.30000000000000004", "2e308", "1e-400"};
        const size_t kind = below(depth > 0 ? 6 : 4);
        if (kind < 2) return plain[below(plain.size())];
        if (kind < 4) return string();
        std::string out = kind == 4 ? "[" : "{";
        const size_t count = below(5);
        for (size_t i = 0; i < count; i++) {
            if (i > 0) out += below(40) == 0 ? " " : ",";
            if (kind == 5) out += string() + (below(3) == 0 ? " : " : ":");
            out += value(depth - 1);
        }
        if (below(20) == 0) out += ",";
        return out + (kind == 4 ? "]" : "}");
    }
    std::string string() {
        static const std::vector<std::string> parts = {
            "a", "b", "ok", "id", "path", "\u00E9", "e\u0301", "\U0001F600", "\uFEFF", "\uFFFE", "\u2028", "\\n", "\\\"", "\\\\",
            "\\/", "\\u0041", "\\u0000", "\\ufeff", "\\uFEFF", "\\ud83d\\ude00", "\\u00e9", " ", "\\x", "\t", "\x7F"};
        std::string out = "\"";
        for (size_t i = below(4); i > 0; i--) out += parts[below(below(4) == 0 ? parts.size() : 22)];
        return out + "\"";
    }
};

// `text` in one of the encodings that JSON may have.
std::string encoded(const std::string &text, size_t form) {
    static const NSStringEncoding all[] = {NSUTF16LittleEndianStringEncoding, NSUTF16BigEndianStringEncoding,
                                           NSUTF32LittleEndianStringEncoding, NSUTF32BigEndianStringEncoding,
                                           NSUTF16StringEncoding,             NSUTF32StringEncoding};
    NSString *s = [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
    NSData *data = [s dataUsingEncoding:all[form]];
    return std::string(static_cast<const char *>(data.bytes), data.length);
}

} // namespace

TEST(random_texts) {
    Maker make;
    size_t taken = 0, wrong = 0;
    std::string first;
    const auto compare = [&](const std::string &text) {
        @autoreleasepool {
            const id want = foundation(text);
            taken += want != nil;
            // Half a pair of surrogates, left by a deleted character: ours reads it as U+FFFD.
            if (want == nil && text.find("ud83d") != std::string::npos) return;
            if (same(want, parseJsonValue(text))) return;
            if (wrong++ == 0) first = text;
        }
    };
    for (int i = 0; i < 60000; i++) {
        std::string text = (make.below(2) == 0 ? "[" + make.value(3) + "]" : "{\"data\":" + make.value(3) + "}");
        if (make.below(10) == 0) text.erase(make.below(text.size()), 1);
        compare(text);
        if (i % 6 == 0) compare(encoded(text, make.below(6)));
    }
    CHECK(taken > 20000, "enough of them are valid");
    CHECK_EQ(wrong, 0u, first.c_str());
}

TEST(numbers) {
    std::mt19937_64 random(7);
    size_t wrong = 0;
    for (int i = 0; i < 20000; i++) {
        std::string digits(1, static_cast<char>('1' + random() % 9));
        for (size_t left = random() % 17; left > 0; left--) digits += static_cast<char>('0' + random() % 10);
        if (random() % 2) digits.insert(1 + random() % digits.size(), ".");
        if (digits.back() == '.') digits += '0';
        if (digits.size() > 18) continue;
        if (random() % 3 == 0) digits += "e" + std::to_string(static_cast<int>(random() % 60) - 30);
        if (random() % 2) digits.insert(0, "-");
        @autoreleasepool { wrong += !same(foundation("[" + digits + "]"), parseJsonValue("[" + digits + "]")); }
    }
    CHECK_EQ(wrong, 0u, "numbers of up to 17 digits");
}
