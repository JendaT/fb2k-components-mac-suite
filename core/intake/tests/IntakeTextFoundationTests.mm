// What the collection search, the activity line and the swap planner do with text, against CoreFoundation and
// Foundation, which did it in earlier versions: each code point, random sequences, and bytes that aren't UTF-8.
#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "intake/IntakeActivity.h"
#include "intake/IntakeCollectionSearch.h"
#include "intake/IntakeSwapPlanner.h"
#include <random>

namespace {
std::string utf8(NSString* s) {
    NSData* bytes = [s dataUsingEncoding:NSUTF8StringEncoding];
    return {static_cast<const char*>(bytes.bytes), bytes.length};
}
NSString* decoded(std::string_view s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
}

std::string foldedKey(const std::string& s) {
    CFStringRef made = CFStringCreateWithBytes(nullptr, reinterpret_cast<const UInt8*>(s.data()), static_cast<CFIndex>(s.size()), kCFStringEncodingUTF8, false);
    std::string key = s;
    if (made) {
        CFMutableStringRef text = CFStringCreateMutableCopy(nullptr, 0, made);
        CFRelease(made);
        CFStringFold(text, kCFCompareCaseInsensitive | kCFCompareDiacriticInsensitive | kCFCompareWidthInsensitive, nullptr);
        key = utf8(CFBridgingRelease(text));
    }
    std::erase_if(key, [](char c) { return c == '[' || c == ']'; });
    return key;
}

std::string otherForm(const std::string& path) {
    NSString* s = decoded(path);
    if (!s) return {};
    const std::string nfc = utf8(s.precomposedStringWithCanonicalMapping);
    if (nfc != path) return nfc;
    const std::string nfd = utf8(s.decomposedStringWithCanonicalMapping);
    return nfd == path ? std::string() : nfd;
}

// The start of the composed character sequence of `s` that byte `cut` lies in.
std::size_t sequenceStart(const std::string& s, std::size_t cut) {
    NSString* text = decoded(s);
    const NSUInteger at = decoded(s.substr(0, cut)).length;
    if (!text || at >= text.length) return cut;
    return utf8([text substringToIndex:static_cast<NSUInteger>(CFStringGetRangeOfComposedCharactersAtIndex((__bridge CFStringRef)text, static_cast<CFIndex>(at)).location)]).size();
}
std::string shortened(const std::string& s, std::size_t most) {
    if (s.size() <= most) return s;
    std::size_t cut = most - 3;
    while (cut > 0 && (s[cut] & 0xC0) == 0x80) --cut;
    // An ASCII character was always taken for the start of one.
    if (cut > 0 && (s[cut] & 0x80) != 0) cut = sequenceStart(s, cut);
    while (cut > 0 && s[cut - 1] == ' ') --cut;
    return s.substr(0, cut) + "\xE2\x80\xA6";
}

std::string utf8(char32_t c) {
    std::string out;
    if (c < 0x80) out += static_cast<char>(c);
    else if (c < 0x800) { out += static_cast<char>(0xC0 | c >> 6); out += static_cast<char>(0x80 | (c & 63)); }
    else if (c < 0x10000) { out += static_cast<char>(0xE0 | c >> 12); out += static_cast<char>(0x80 | (c >> 6 & 63)); out += static_cast<char>(0x80 | (c & 63)); }
    else { out += static_cast<char>(0xF0 | c >> 18); out += static_cast<char>(0x80 | (c >> 12 & 63)); out += static_cast<char>(0x80 | (c >> 6 & 63)); out += static_cast<char>(0x80 | (c & 63)); }
    return out;
}
int shownCount = 0;
bool same(const char* what, const std::string& s, const std::string& got, const std::string& want) {
    if (got != want && ++shownCount <= 20) std::printf("%s differs: <%s>: <%s>, expected <%s>\n", what, s.c_str(), got.c_str(), want.c_str());
    return got == want;
}
bool sameSearch(const std::string& s) { return same("the search", s, jl::intake::searchKey("a" + s + "a"), foldedKey("a" + s + "a")); }
// With the text first, where a byte order mark counts as one. Keys are trimmed, so not for texts with spaces around.
bool sameStart(const std::string& s) { return same("the search, first", s, jl::intake::searchKey(s + "a"), foldedKey(s + "a")); }
bool sameForm(const std::string& s) { return same("the other form", s, jl::intake::otherNormalizationForm("/a" + s), otherForm("/a" + s)); }
}

TEST(everyCodePoint) {
    int search = 0, form = 0;
    for (char32_t c = 0x80; c <= 0x10FFFF; ++c) @autoreleasepool {
        if (c >= 0xD800 && c <= 0xDFFF) continue;
        if (!sameSearch(utf8(c))) ++search;
        if (!sameForm(utf8(c))) ++form;
    }
    CHECK_EQ(search, 0);
    CHECK_EQ(form, 0);
}

TEST(randomTexts) {
    const char* parts[] = {"a", "E", " ", "e\xCC\x81", "\xC3\xA9", "\xCC\x81", "\xCC\xA3", "\xC5\x99", "\xC4\xB0", "\xC3\x9F",
        "\xE1\x84\x80", "\xE1\x85\xA1", "\xE1\x86\xA8", "\xEA\xB0\x80", "\xF0\x9F\x91\xA8", "\xE2\x80\x8D", "\xF0\x9F\x91\xA9",
        "\xF0\x9F\x87\xA8", "\xF0\x9F\x87\xBF", "\xEF\xB8\x8F", "\xF0\x9F\x8F\xBD", "\xEF\xBC\xA1", "\xE3\x81\x8B", "\xE3\x82\x99",
        "\xF0\x9D\x96\x82", "\xE0\xA4\x95", "\xE0\xA5\x8D", "\xE0\xA4\xBF", "\xE2\x84\xAB"};
    std::mt19937 random(5);
    int search = 0, form = 0, cuts = 0;
    for (int i = 0; i < 40000; ++i) @autoreleasepool {
        std::string s;
        for (auto n = random() % 9 + 1; n > 0; --n) s += parts[random() % std::size(parts)];
        if (!sameSearch(s)) ++search;
        if (!sameForm(s)) ++form;
        const std::size_t most = random() % s.size() + 3;
        if (!same("the cut", s + " at " + std::to_string(most), jl::intake::activityShorten(s, most), shortened(s, most))) ++cuts;
    }
    CHECK_EQ(search, 0);
    CHECK_EQ(form, 0);
    CHECK_EQ(cuts, 0);
}

TEST(byteOrderMarkFirst) {
    const char* parts[] = {"\uFEFF", "\uFEFF", "a", "E", "\u00E9", "\u0301", "\u200D", "\uFF21", "\U0001F468", "\xA9", "\xFF", "["};
    std::mt19937 random(6);
    int search = 0;
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        std::string s = "\uFEFF";
        for (auto n = random() % 6; n > 0; --n) s += parts[random() % std::size(parts)];
        if (!sameStart(s)) ++search;
    }
    CHECK_EQ(search, 0);
}

TEST(notUtf8) {
    for (const char* s : {"\xFF", "caf\xC3", "\xC0\x80", "\xED\xA0\x80", "\xF4\x90\x80\x80", "\xEF\xBB\xBFx\xC3\xA9", "\xEF\xBB\xBF\xEF\xBB\xBF\xC3\xA9"}) {
        CHECK(sameSearch(s));
        CHECK(sameForm(s));
        CHECK(same("the other form, first", s, jl::intake::otherNormalizationForm(s), otherForm(s)));
    }
}
