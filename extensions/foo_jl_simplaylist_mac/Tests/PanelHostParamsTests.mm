//
//  PanelHostParamsTests.mm
//  foo_simplaylist_mac
//
//  The layout parameters as foobar2000 hands them over: what isn't a dictionary, and keys and values that aren't strings
//  (a typed-in layout can't make one, but the parse mustn't send UTF8String to a number). What the strings mean is
//  core/simplaylist/tests/PanelHostParamsTests.cpp's.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#include "simplaylist/PanelHostParams.h"
#include "../src/Core/CoreNames.h"
#include "Bridge.h"
#import "TestHarness.h"

#include <string>

using namespace simplaylist;

namespace {

PanelHostParams parse(id params) { return parsePanelHostParams(jl::hostParameters(params)); }

#define CHECK_STR(actual, expected, what)                                        \
    do {                                                                         \
        g_checks++;                                                              \
        const std::string chk_a = (actual), chk_e = (expected);                  \
        if (chk_a != chk_e) {                                                    \
            FAIL_AT(__FILE__, __LINE__, "%s: got \"%s\", expected \"%s\"", what, \
                    chk_a.c_str(), chk_e.c_str());                               \
        }                                                                        \
    } while (0)

bool isDefault(const PanelHostParams &params) {
    return !params.shell && params.slot.empty() && params.chrome == PanelChrome::Full &&
           params.bind == PanelBindKind::Active && params.bindText.empty() && !params.bindRef && !params.style;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "not a dictionary";
            CHECK(isDefault(parse(nil)), "nil");
            CHECK(isDefault(parse(@{})), "empty");
            CHECK(isDefault(parse(@[ @"jl_host", @"shell" ])), "an NSArray as the whole input");
            CHECK(isDefault(parse(@"jl_host=shell")), "an NSString as the whole input");
            CHECK(isDefault(parse(@1)), "an NSNumber as the whole input");
            CHECK(isDefault(parse([NSNull null])), "NSNull as the whole input");
        }

        {
            g_context = "keys and values that aren't strings";
            CHECK(isDefault(parse(@{@"jl_host" : @1})), "an NSNumber value");
            CHECK(isDefault(parse(@{@"jl_host" : [NSNull null]})), "an NSNull value");
            CHECK(isDefault(parse(@{@"jl_slot" : @42})), "an NSNumber slot");
            CHECK(isDefault(parse(@{@"jl_bind" : @[ @"active" ]})), "an NSArray bind");
            CHECK(isDefault(parse(@{@"jl_chrome" : @{@"none" : @"none"}})), "a dictionary chrome");
            CHECK(isDefault(parse(@{@1 : @"shell"})), "an NSNumber key");
            CHECK(isDefault(parse(@{[NSNull null] : @"shell"})), "an NSNull key");

            const PanelHostParams mixed = parse(@{
                @1 : @"shell",
                [NSNull null] : @"none",
                @"jl_chrome" : @2,
                @"jl_host" : @"shell",
                @"jl_slot" : @"main",
            });
            CHECK(mixed.shell, "the string pairs beside them are still read");
            CHECK_STR(mixed.slot, "main", "slot beside them");
            CHECK(mixed.chrome == PanelChrome::Full, "the number chrome is skipped");
        }

        {
            g_context = "a string of a subclass";
            NSMutableDictionary *params = [NSMutableDictionary dictionary];
            params[@"jl_host"] = [NSMutableString stringWithString:@"shelL"];
            CHECK(parse(params).shell, "an NSMutableString in an NSMutableDictionary");
        }
    }
    TEST_MAIN_END();
}
