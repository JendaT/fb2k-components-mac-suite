//
//  SearchHostParamsTests.mm
//  foo_simplaylist_mac
//
//  The jl_search element's layout parameters as foobar2000 hands them over: what isn't a dictionary, a value that isn't a
//  string. What the strings mean is core/simplaylist/tests/SearchHostParamsTests.cpp's.
//
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#include "simplaylist/SearchHostParams.h"
#include "../src/Core/CoreNames.h"
#include "Bridge.h"
#import "TestHarness.h"

using namespace simplaylist;

namespace {

SearchHostParams parse(id params) { return parseSearchHostParams(jl::hostParameters(params)); }

bool isDefault(const SearchHostParams &params) {
    return params.browser == SearchBrowser::Embedded && !params.panel.shell && params.panel.slot.empty() &&
           params.panel.chrome == PanelChrome::Full && !params.panel.style;
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "not a dictionary";
            CHECK(isDefault(parse(nil)), "nil");
            CHECK(isDefault(parse(@{})), "empty");
            CHECK(isDefault(parse(@[ @"jl_browser", @"none" ])), "an NSArray");
            CHECK(isDefault(parse(@"jl_browser=none")), "an NSString");
            CHECK(isDefault(parse([NSNull null])), "NSNull");
        }

        {
            g_context = "jl_browser";
            CHECK(parse(@{@"jl_browser" : @"none"}).browser == SearchBrowser::None, "none");
            CHECK(parse(@{@"jl_browser" : @1}).browser == SearchBrowser::Embedded, "a number");
        }
    }
    TEST_MAIN_END();
}
