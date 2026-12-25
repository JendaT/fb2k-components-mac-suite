#import <Foundation/Foundation.h>
#include "HostTextCases.h"
#include "album_art/HostText.h"
#include "common/tests/Check.h"

namespace {

std::optional<std::string> foundation(const char* bytes) {
    NSString* s = [NSString stringWithUTF8String:bytes];
    return s ? std::optional<std::string>(s.UTF8String) : std::nullopt;
}

TEST(sameAsFoundation) {
    for (const auto& [bytes, expected] : kHostTexts) CHECK(foundation(bytes) == expected);
}

// All pairs of bytes from the classes that UTF-8 has, in front of and behind plain text.
TEST(pairs) {
    const unsigned char kinds[] = {'a', 0x80, 0x9F, 0xA9, 0xBF, 0xC0, 0xC2, 0xC3, 0xDF, 0xE0, 0xE2, 0xED, 0xEF, 0xF0, 0xF4, 0xF8, 0xFE, 0xFF};
    for (unsigned char a : kinds) for (unsigned char b : kinds) for (unsigned char c : kinds) {
        const char bytes[] = {'x', char(a), char(b), char(c), 'y', 0};
        const auto got = jl::album_art::hostText(bytes), want = foundation(bytes);
        if (got != want) std::printf("%02x %02x %02x\n", a, b, c);
        CHECK(got == want);
    }
}

}  // namespace
