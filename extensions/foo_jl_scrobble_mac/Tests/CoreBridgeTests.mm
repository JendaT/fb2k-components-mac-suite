//
//  CoreBridgeTests.mm
//  foo_jl_scrobble_mac
//
//  Unit tests for the string conversions between Foundation and the core.
//

#import <Foundation/Foundation.h>
#import "../src/Core/CoreBridge.h"

#include "common/tests/Check.h"

static NSString *fromUnits(std::u16string_view units) {
    return [NSString stringWithCharacters:reinterpret_cast<const unichar *>(units.data())
                                   length:units.size()];
}

TEST(plain_text) {
    @autoreleasepool {
        CHECK_EQ(ScrobbleString(nil), "");
        CHECK_EQ(ScrobbleString(@""), "");
        CHECK([ScrobbleNSString("") isEqualToString:@""]);
        for (NSString *s in @[@"abc", @"P\u0159\u00EDli\u0161", @"\u4E2D\u6587", @"a\U0001F3B5b"]) {
            CHECK_EQ(ScrobbleString(s), std::string(s.UTF8String));
            CHECK([ScrobbleNSString(ScrobbleString(s)) isEqualToString:s]);
        }
    }
}

// The rest of the text survives half a character
TEST(lone_surrogate) {
    @autoreleasepool {
        CHECK_EQ(ScrobbleString(fromUnits({u"a\xD83C" u"b", 3})), "a\xEF\xBF\xBD" "b");
        CHECK_EQ(ScrobbleString(fromUnits({u"ab\xD83C", 3})), "ab\xEF\xBF\xBD");
        CHECK_EQ(ScrobbleString(fromUnits({u"\xDFB5" u"ab", 3})), "\xEF\xBF\xBD" "ab");
    }
}

TEST(leading_byte_order_mark) {
    @autoreleasepool {
        NSString *s = fromUnits(u"\uFEFFa");
        CHECK_EQ(ScrobbleString(s), "\xEF\xBB\xBF" "a");
        CHECK_EQ(ScrobbleNSString("\xEF\xBB\xBF" "a").length, 2);
        CHECK([ScrobbleNSString(ScrobbleString(s)) isEqualToString:s]);
    }
}

TEST(zero_character) {
    @autoreleasepool {
        CHECK_EQ(ScrobbleString(fromUnits({u"a\0b", 3})), std::string("a\0b", 3));
        CHECK_EQ(ScrobbleNSString(std::string("a\0b", 3)).length, 3);
    }
}

TEST(invalid_utf8) {
    @autoreleasepool {
        CHECK([ScrobbleNSString("a\xFF") isEqualToString:@""]);
        CHECK([ScrobbleNSString("\xED\xA0\xBC") isEqualToString:@""]);
    }
}
