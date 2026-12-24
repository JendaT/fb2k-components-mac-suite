#import <Foundation/Foundation.h>
#include <filesystem>
#include <random>
#include "common/Path.h"
#include "common/tests/Check.h"

// core's POSIX rules beside NSString's on random paths.

namespace path = jl::path;
using enum path::Style;

namespace {
std::string utf8(NSString* s) { return s.UTF8String; }
NSString* ns(const std::string& s) { return @(s.c_str()); }

std::string randomPath(std::mt19937& random) {
    static const char* const pieces[] = {"/", "/", "/", "//", ".", ".", "..", "...", "a", "b", "Qz7", " ", "\\", ":", "\t",
        "\xC3\xA9", "e\xCC\x81", "\xE2\x80\xAE", "\xE2\x80\x8F", "\xE2\x80\xA8", "\xE2\x81\xA6", "\xD8\x9C", "\xF0\x9F\x8E\xB5", ".flac"};
    std::string out;
    for (auto n = random() % 9; n > 0; --n) out += pieces[random() % std::size(pieces)];
    return out;
}
}

TEST(namesAreThoseOfNSString) {
    std::mt19937 random(20261224);
    for (int i = 0; i < 40000; ++i) @autoreleasepool {
        const std::string p = randomPath(random), q = randomPath(random);
        NSString* s = ns(p);
        CHECK_EQ(path::fileName(p, Posix), utf8(s.lastPathComponent));
        CHECK_EQ(path::extension(p, Posix), utf8(s.pathExtension));
        CHECK_EQ(path::stem(p, Posix), utf8(s.lastPathComponent.stringByDeletingPathExtension));
        CHECK_EQ(path::parent(p, Posix), utf8(s.stringByDeletingLastPathComponent));
        // NSString takes a base of two backslashes for a root of its own.
        if (path::join(p, "", Posix) != "\\\\") CHECK_EQ(path::join(p, q, Posix), utf8([s stringByAppendingPathComponent:ns(q)]));
        CHECK_EQ(path::isAbsolute(p, Posix), static_cast<bool>(s.absolutePath));

        // Foundation adds "/" at the end for a trailing separator; core doesn't.
        NSMutableArray<NSString*>* expected = [s.pathComponents mutableCopy];
        if (expected.count > 1 && [expected.lastObject isEqualToString:@"/"]) [expected removeLastObject];
        std::string all, allExpected;
        for (const std::string_view c : path::components(p, Posix)) all.append(c) += '\n';
        for (NSString* c in expected) allExpected += utf8(c) + '\n';
        CHECK_EQ(all, allExpected);
    }
}

TEST(extensionsAreThoseOfNSStringForEveryCharacter) {
    for (char32_t c = 1; c < 0x110000; ++c) @autoreleasepool {
        if (c == '/' || (c >= 0xD800 && c < 0xE000)) continue;
        NSString* s = [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding];
        s = [NSString stringWithFormat:@"x.a%@b", s];
        const std::string text = utf8(s), expected = utf8(s.pathExtension);
        if (path::extension(text, Posix) != expected) CHECK_EQ(text, expected);
    }
    CHECK(true);
}

TEST(normalizeIsLexicallyNormal) {
    std::mt19937 random(41);
    for (int i = 0; i < 40000; ++i) {
        const std::string p = randomPath(random);
        std::string expected = std::filesystem::path(p).lexically_normal().string();
        // The standard keeps a separator at the end, and two at the start may be special to it.
        while (expected.size() > 1 && expected.back() == '/') expected.pop_back();
        if (expected.starts_with("//")) expected.erase(0, 1);
        CHECK_EQ(path::normalize(p, Posix), expected);
        CHECK_EQ(path::normalize(expected, Posix), expected);
    }
}

TEST(normalizeIsStandardizingPath) {
    std::mt19937 random(42);
    for (int i = 0; i < 20000; ++i) @autoreleasepool {
        // No links on the way: the first folder doesn't exist. Foundation leaves ".." in relative paths.
        const std::string p = "/no such folder" + randomPath(random);
        CHECK_EQ(path::normalize(p, Posix), utf8(ns(p).stringByStandardizingPath));
    }
}
