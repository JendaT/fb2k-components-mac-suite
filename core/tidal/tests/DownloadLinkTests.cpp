//
//  DownloadLinkTests.mm
//  foo_jl_tidal_mac
//
//  Unit tests for the logic that ties playlist entries to downloaded files:
//  save keys from playlist paths, track ids from paths and tags, and the
//  Pull substitution of imported items by downloaded files.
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

static void testTrackIDForPath(void) {
    CHECK_STREQ([Link trackIDForPath:@"tidal://track/123" tagValue:nil], @"123", "tidal path");
    CHECK_STREQ([Link trackIDForPath:@"tidal://track/123?q=HIGH" tagValue:nil], @"123", "pinned path, id only");
    CHECK_STREQ([Link trackIDForPath:@"tidal://track/123" tagValue:@"999"], @"123",
                "a tidal path wins over any tag");
    CHECK_STREQ([Link trackIDForPath:@"https://tidal.com/browse/track/55" tagValue:nil], @"55", "web track link");
    CHECK([Link trackIDForPath:@"tidal://album/5" tagValue:@"7"] == nil, "album link is no track, tag or not");

    NSString *local = @"file:///Users/x/income/Artist [2020] Album/01 - Song.flac";
    CHECK_STREQ([Link trackIDForPath:local tagValue:@"4242"], @"4242", "downloaded file: the tag");
    CHECK_STREQ([Link trackIDForPath:local tagValue:@" 4242\n"], @"4242", "surrounding whitespace trimmed");
    CHECK([Link trackIDForPath:local tagValue:nil] == nil, "no tag (or info not loaded): no id");
    CHECK([Link trackIDForPath:local tagValue:@""] == nil, "empty tag");
    CHECK([Link trackIDForPath:local tagValue:@"12a"] == nil, "non-numeric tag rejected");
    CHECK([Link trackIDForPath:local tagValue:@"1/../2"] == nil, "path-like tag rejected");
    CHECK([Link trackIDForPath:local tagValue:@"-5"] == nil, "sign rejected");
    CHECK([Link trackIDForPath:local tagValue:@"123456789012345678901"] == nil, "over 20 digits rejected");
    CHECK_STREQ([Link trackIDForPath:@"mac-volume://ABCD/music/x.flac" tagValue:@"8"], @"8",
                "volume path with a tag");
    CHECK_STREQ([Link trackIDForPath:@"https://radio.example/stream" tagValue:@"8"], @"8",
                "a non-TIDAL https path falls back to the tag");
    CHECK_STREQ([Link trackIDForPath:nil tagValue:@"31"], @"31", "no path: the tag");
    CHECK([Link trackIDForPath:nil tagValue:nil] == nil, "nothing");
}

static NSArray<NSNumber *> *indices(NSArray<NSString *> *imported, NSArray<NSString *> *local) {
    return [Link substitutionIndicesForImportedIDs:imported localIDs:local];
}

static NSUInteger at(NSArray<NSNumber *> *a, NSUInteger i) {
    return i < a.count ? a[i].unsignedIntegerValue : (NSUInteger)-2;
}

static void testSubstitution(void) {
    // TIDAL order: 1 2 3 4; the playlist held local files for 3 and 1.
    NSArray<NSNumber *> *r = indices(@[@"1", @"2", @"3", @"4"], @[@"3", @"1"]);
    CHECK_EQ(r.count, 4u, "one entry per imported item");
    CHECK_EQ(at(r, 0), 1u, "track 1 -> local index 1");
    CHECK_EQ(at(r, 1), (NSUInteger)NSNotFound, "track 2 keeps its import");
    CHECK_EQ(at(r, 2), 0u, "track 3 -> local index 0");
    CHECK_EQ(at(r, 3), (NSUInteger)NSNotFound, "track 4 keeps its import");

    r = indices(@[@"1", @"1"], @[@"1"]);
    CHECK(at(r, 0) == 0 && at(r, 1) == 0, "an id imported twice gets the local file twice");

    r = indices(@[@"5"], @[@"5", @"5"]);
    CHECK_EQ(at(r, 0), 0u, "the first local file with an id wins");

    r = indices(@[@"9"], @[@"3"]);
    CHECK_EQ(at(r, 0), (NSUInteger)NSNotFound, "a local file no longer on TIDAL replaces nothing");

    r = indices(@[], @[@"3"]);
    CHECK_EQ(r.count, 0u, "nothing imported");

    r = indices(@[@"1", @"2"], @[]);
    CHECK(at(r, 0) == NSNotFound && at(r, 1) == NSNotFound, "no local files: all imports kept");

    r = indices(@[@"", @"2"], @[@"", @"2"]);
    CHECK_EQ(at(r, 0), (NSUInteger)NSNotFound, "an empty imported id never matches");
    CHECK_EQ(at(r, 1), 1u, "an empty local id is skipped, indices stay aligned");
}

int main(void) {
    @autoreleasepool {
        testSaveKeys();
        testTrackIDForPath();
        testSubstitution();
    }
    return testHarnessFinish("DownloadLink");
}
