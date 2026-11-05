//
//  DragPayloadTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for the TIDAL browser drag payload check. Compiled standalone
//  (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "../src/Core/DragPayload.h"
#import "TestHarness.h"

using simplaylist::validatedTidalDragURLs;

// Oversize boundary; matches the cap in validatedTidalDragURLs.
static const NSUInteger kCap = 1000000;

static NSArray<NSString *> *urlsOfCount(NSUInteger count) {
    NSMutableArray<NSString *> *urls = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [urls addObject:@"tidal://track/1"];
    return urls;
}

int main(void) {
    @autoreleasepool {

    {
        g_context = "valid";
        NSArray<NSString *> *urls = @[@"tidal://track/1", @"tidal://track/2"];
        checkArray(validatedTidalDragURLs(@{@"urls": urls}), urls, "urls alone");
        // What the TIDAL browser actually sends.
        checkArray(validatedTidalDragURLs(@{@"type": @"tidal", @"urls": urls}), urls,
                   "extra key passes");
    }

    {
        g_context = "wrong-root";
        CHECK(validatedTidalDragURLs(nil) == nil, "nil root");
        CHECK(validatedTidalDragURLs(@[@"tidal://track/1"]) == nil, "array root");
        CHECK(validatedTidalDragURLs(@"tidal://track/1") == nil, "string root");
    }

    {
        g_context = "wrong-urls";
        CHECK(validatedTidalDragURLs(@{@"type": @"tidal"}) == nil, "urls missing");
        CHECK(validatedTidalDragURLs(@{@"urls": @"tidal://track/1"}) == nil, "string urls");
        CHECK(validatedTidalDragURLs(@{@"urls": @{@"a": @"b"}}) == nil, "dictionary urls");
    }

    {
        g_context = "wrong-element";
        NSArray *withNumber = @[@"tidal://track/1", @42];
        CHECK(validatedTidalDragURLs(@{@"urls": withNumber}) == nil, "number element");
        NSArray *withArray = @[@[@"tidal://track/1"]];
        CHECK(validatedTidalDragURLs(@{@"urls": withArray}) == nil, "nested array element");
    }

    {
        g_context = "empty";
        // A valid shape with nothing in it; the drop handler treats it as no drop.
        NSArray<NSString *> *result = validatedTidalDragURLs(@{@"urls": @[]});
        CHECK(result != nil, "empty array is a valid shape");
        CHECK_EQ(result.count, 0, "and stays empty");
    }

    {
        g_context = "oversize";
        CHECK_EQ(validatedTidalDragURLs(@{@"urls": urlsOfCount(kCap)}).count, kCap,
                 "at the cap passes");
        CHECK(validatedTidalDragURLs(@{@"urls": urlsOfCount(kCap + 1)}) == nil,
              "over the cap is rejected");
    }

    }
    TEST_MAIN_END();
}
