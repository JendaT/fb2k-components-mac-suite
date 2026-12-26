// The NFC of IntakePath and IntakeTargetPath against CoreFoundation, which made the keys and texts of earlier versions:
// each code point by itself and before combining marks, random sequences, long runs of marks, and bytes that aren't
// UTF-8. The one difference is recorded in longRuns.
#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "intake/IntakePath.h"
#include "intake/IntakeTargetPath.h"
#include <random>

namespace {
std::string composed(const std::string& s) {
    CFStringRef made = CFStringCreateWithBytes(nullptr, reinterpret_cast<const UInt8*>(s.data()), static_cast<CFIndex>(s.size()), kCFStringEncodingUTF8, false);
    if (!made) return s;
    CFMutableStringRef text = CFStringCreateMutableCopy(nullptr, 0, made);
    CFRelease(made);
    CFStringNormalize(text, kCFStringNormalizationFormC);
    const CFRange all = CFRangeMake(0, CFStringGetLength(text));
    CFIndex size = 0;
    CFStringGetBytes(text, all, kCFStringEncodingUTF8, 0, false, nullptr, 0, &size);
    std::string out(static_cast<std::size_t>(size), '\0');
    const CFIndex converted = CFStringGetBytes(text, all, kCFStringEncodingUTF8, 0, false, reinterpret_cast<UInt8*>(out.data()), size, nullptr);
    CFRelease(text);
    return converted == all.length ? out : s;
}
std::string hex(const std::string& s) {
    std::string out;
    for (const char c : s) { char b[4]; std::snprintf(b, sizeof b, "%02X ", static_cast<unsigned char>(c)); out += b; }
    return out;
}
int shownCount = 0;
bool same(const std::string& s) {
    std::string key;
    const std::string want = composed(s);
    const bool ok = jl::intake::nfcText(s) == want
        && jl::intake::normalizePath("/a/" + s, key, jl::path::Style::Posix) == jl::intake::PathStatus::Ok && key == composed("/a/" + s);
    if (!ok && ++shownCount <= 20) std::printf("differs: %s-> %s, expected %s\n", hex(s).c_str(), hex(jl::intake::nfcText(s)).c_str(), hex(want).c_str());
    return ok;
}
std::string utf8(char32_t c) {
    std::string out;
    if (c < 0x80) out += static_cast<char>(c);
    else if (c < 0x800) { out += static_cast<char>(0xC0 | c >> 6); out += static_cast<char>(0x80 | (c & 63)); }
    else if (c < 0x10000) { out += static_cast<char>(0xE0 | c >> 12); out += static_cast<char>(0x80 | (c >> 6 & 63)); out += static_cast<char>(0x80 | (c & 63)); }
    else { out += static_cast<char>(0xF0 | c >> 18); out += static_cast<char>(0x80 | (c >> 12 & 63)); out += static_cast<char>(0x80 | (c >> 6 & 63)); out += static_cast<char>(0x80 | (c & 63)); }
    return out;
}
bool scalar(char32_t c) { return c != '/' && (c < 0xD800 || c > 0xDFFF); }
}

TEST(everyCodePoint) {
    int alone = 0, marked = 0;
    for (char32_t c = 0x80; c <= 0x10FFFF; ++c) @autoreleasepool {
        if (!scalar(c)) continue;
        if (!same(utf8(c))) ++alone;
        if (c < 0x3100 && !same(utf8(c) + "\xCC\x81\xCC\xA3")) ++marked;   // acute, then a dot below: out of order
    }
    CHECK_EQ(alone, 0);
    CHECK_EQ(marked, 0);
}

TEST(randomTexts) {
    std::mt19937 random(11);
    const char32_t starts[] = {'a', 'A', 0xC0, 0x300, 0x370, 0x5D0, 0x900, 0x1100, 0x1161, 0x11A8, 0x1E00, 0x3040, 0xAC00, 0xF900, 0x1D15E, 0x20000};
    int wrong = 0;
    for (int i = 0; i < 60000; ++i) @autoreleasepool {
        std::string s;
        for (unsigned n = 1 + random() % 8; n > 0; --n) {
            const char32_t c = starts[random() % std::size(starts)] + random() % 0x50;
            if (scalar(c)) s += utf8(c);
        }
        if (random() % 8 == 0 && !s.empty()) s.erase(random() % s.size(), 1);   // mostly not UTF-8 any more
        if (random() % 8 == 0) s.insert(random() % (s.size() + 1), 1, '\xA9');
        if (random() % 8 == 0) s.insert(0, "\uFEFF");
        if (!s.empty() && !same(s)) ++wrong;
    }
    CHECK_EQ(wrong, 0);
}

TEST(longRuns) {
    std::mt19937 random(12);
    int wrong = 0;
    for (int i = 0; i < 3000; ++i) @autoreleasepool {
        std::string s = "e";
        for (unsigned n = 1 + random() % 150; n > 0; --n) s += utf8(0x300 + random() % 0x40);
        if (!same(s)) ++wrong;
    }
    CHECK_EQ(wrong, 0);
    // CoreFoundation loses marks when U+0344 makes a run of 64 or more; they are kept now.
    std::string s = "e";
    for (int i = 0; i < 31; ++i) s += "\u0344";
    CHECK(same(s));
    s += "\u0344";
    CHECK_EQ(composed(s).size(), 124u);
    CHECK_EQ(jl::intake::nfcText(s).size(), 128u);
}

TEST(randomBytes) {
    std::mt19937 random(13);
    const unsigned char often[] = {0xA9, 0xA9, 0xC3, 0xE2, 0x80, 0xCC, 0x81, 0xF0, 0x9F, 'e'};
    int wrong = 0;
    for (int i = 0; i < 60000; ++i) @autoreleasepool {
        std::string s;
        for (unsigned n = 1 + random() % 6; n > 0; --n) s += static_cast<char>(random() % 4 ? often[random() % std::size(often)] : 0x80 + random() % 0x80);
        if (!same(s)) ++wrong;
    }
    CHECK_EQ(wrong, 0);
}

TEST(bytes) {
    for (const std::string& s : {std::string("\xFF"), std::string("e\xCC\x81\xFF"), std::string("\xC0\xAF"), std::string("\xED\xA0\x80"),
                                 std::string("\xF4\x90\x80\x80"), std::string("e\xCC"), std::string("\xEF\xBB\xBF" "e\xCC\x81"),
                                 std::string("\xEF\xBF\xBE" "e\xCC\x81"), std::string("\xEF\xBB\xBF\xEF\xBB\xBF" "e\xCC\x81"), std::string("\xEF\xBB\xBF\xFF"),
                                 std::string("\uFFFDe\u0301"), std::string("\uFFFD\u1113\u116Ae\u0301"), std::string("a\xA9" "b"), std::string("\uFEFF\xA9" "e\u0301"),
                                 std::string("\uFEFF"), std::string("\uFEFF\u1113\u116A"), std::string("\xA9\u1113\u116A"), std::string("\u0721\u0303\u0F73"), std::string("e\0e\xCC\x81", 5)})
        CHECK(same(s));
}
