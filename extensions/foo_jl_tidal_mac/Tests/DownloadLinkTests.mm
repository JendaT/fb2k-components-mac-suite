//
//  DownloadLinkTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for the logic that ties playlist entries to downloaded files:
//  save keys from playlist paths.
//

#import <Foundation/Foundation.h>
#import "../src/Core/DownloadLink.h"
#include "TestHarness.h"

typedef JLTidalDownloadLink Link;

static void testSaveKeys(void) {
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/123456"], @"123456", "unpinned track -> id");
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/123456?q=LOSSLESS"], @"123456|LOSSLESS",
                "pinned track -> id|QUALITY");
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/9?q=HIGH"], @"9|HIGH", "HIGH pin");
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/9?q=HI_RES_LOSSLESS"], @"9|HI_RES_LOSSLESS",
                "HI_RES_LOSSLESS pin");
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/9?q=BOGUS"], @"9",
                "unknown pin plays at the preference, so it saves as unpinned");
    CHECK_STREQ([Link saveKeyForPath:@"https://tidal.com/browse/track/77"], @"77", "web track link");

    CHECK([Link saveKeyForPath:@"tidal://album/5"] == nil, "album is not a track");
    CHECK([Link saveKeyForPath:@"tidal://playlist/abc-def"] == nil, "playlist is not a track");
    CHECK([Link saveKeyForPath:@"file:///Users/x/Music/01 - A.flac"] == nil, "local file");
    CHECK([Link saveKeyForPath:@""] == nil, "empty");
    CHECK([Link saveKeyForPath:nil] == nil, "nil");

    // Two spellings of one pinned track share the key, which is why the
    // swap context keeps every spelling per key.
    CHECK_STREQ([Link saveKeyForPath:@"tidal://track/42?q=LOW"],
                [Link saveKeyForPath:@"tidal://track/42?q=LOW&x=1"], "same key for two spellings");
    CHECK(![[Link saveKeyForPath:@"tidal://track/42"] isEqualToString:
            [Link saveKeyForPath:@"tidal://track/42?q=LOW"]], "pinned and unpinned are different keys");
}

int main(void) {
    @autoreleasepool {
        testSaveKeys();
    }
    return testHarnessFinish("DownloadLink");
}
