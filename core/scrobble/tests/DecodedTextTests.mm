//
//  DecodedTextTests.mm
//  foo_jl_scrobble_mac
//
//  decodedText() gives the same as NSString, on bytes put together at random.
//  PlaybackWatcherTests.cpp has the cases that matter for tags.
//

#import <Foundation/Foundation.h>

#include "scrobble/DecodedText.h"

#include <random>

#include "common/tests/Check.h"

static std::optional<std::string> text(NSString *s) {
    return s ? std::optional<std::string>(s.UTF8String) : std::nullopt;
}

TEST(random_bytes) {
    static const char *const pieces[] = {
        "\xEF\xBB\xBF", "\xEF\xBB\xBF", "\xA9", "\xA9", "\xC2\xA9", "\xC2", "\u20AC", "\xE2", "\x82", "\U0001F3B5", "\xF0", "\xEF", "\xBB", "\xBF",
        "a", "Z", " ", "\u00E9", "\xE9", "\x80", "\xED\xA0\x80", "\xC0\x80", "\xF4\x90\x80\x80", "\uFFFD", "\x01"};
    std::mt19937 random(20261225);
    int repaired = 0;
    for (int i = 0; i < 100000; ++i) {
        @autoreleasepool {
            std::string bytes;
            for (std::size_t n = 1 + random() % 6; n > 0; --n) bytes += pieces[random() % std::size(pieces)];
            const auto got = jl::scrobble::decodedText(bytes);
            CHECK(got == text([NSString stringWithUTF8String:bytes.c_str()]));
            CHECK(got == text([[NSString alloc] initWithData:[NSData dataWithBytes:bytes.data() length:bytes.size()] encoding:NSUTF8StringEncoding]));
            repaired += got && !jl::text::isValidUtf8(bytes);
        }
    }
    CHECK(repaired > 3000);
}
