//
//  RelatedTests.mm
//  foo_jl_tidal_mac
//
//  The ids for what is related to a track: made, taken apart, and refused
//  when anything but digits stands where TIDAL's id belongs.
//

#import <Foundation/Foundation.h>
#import "../src/Core/TidalRelated.h"
#include "TestHarness.h"

using namespace tidal;

static void testNumericID(void) {
    CHECK(isNumericID(@"0") && isNumericID(@"123456789"), "digits");
    CHECK(!isNumericID(nil) && !isNumericID(@""), "nothing");
    for (NSString *bad in @[@"12a", @" 1", @"1 ", @"-1", @"1/2", @"1.5", @"\u0661\u0662"]) {
        CHECK(!isNumericID(bad), "not an id: '%s'", bad.UTF8String);
    }
}

static void testRadioID(void) {
    CHECK(radioID("123") == "radio:track:123", "radio: id (%s)", radioID("123").c_str());
    CHECK_STREQ(trackIDOfRadioID(@"radio:track:123"), @"123", "radio: the track");
    CHECK(trackIDOfRadioID(nil) == nil, "radio: nil");
    for (NSString *bad in @[@"", @"123", @"radio:track:", @"radio:track:12a", @"radio:track:1/../2",
                            @"radio:artist:1", @"radio:1", @"RADIO:TRACK:1", @" radio:track:1"]) {
        CHECK(trackIDOfRadioID(bad) == nil, "radio: refused '%s'", bad.UTF8String);
    }
}

int main(void) {
    @autoreleasepool {
        testNumericID();
        testRadioID();
    }
    return testHarnessFinish("Related");
}
