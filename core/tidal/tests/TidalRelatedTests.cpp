//
//  RelatedTests.mm
//  foo_jl_tidal_mac
//
//  The ids for what is related to a track: made, taken apart, and refused
//  when anything but digits stands where TIDAL's id belongs. And which of them
//  a track gets, known or not.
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

static void testOfTrackID(void) {
    CHECK(ofTrackID("123") == "of-track:123", "of-track: id (%s)", ofTrackID("123").c_str());
    CHECK_STREQ(trackIDOfOfTrackID(@"of-track:123"), @"123", "of-track: the track");
    CHECK(isOfTrackID(@"of-track:12a") && trackIDOfOfTrackID(@"of-track:12a") == nil, "of-track: malformed");
    CHECK(isOfTrackID(@"of-track:") && trackIDOfOfTrackID(@"of-track:") == nil, "of-track: empty");
    CHECK(!isOfTrackID(@"123") && !isOfTrackID(nil) && trackIDOfOfTrackID(@"123") == nil, "of-track: a plain id");
    CHECK(trackIDOfRadioID(@"of-track:123") == nil && trackIDOfOfTrackID(@"radio:track:123") == nil,
          "of-track: not a radio, nor the other way");
}

static JLTidalTrack *track(NSDictionary *extra) {
    NSMutableDictionary *d = [@{@"id": @123, @"title": @"Song"} mutableCopy];
    [d addEntriesFromDictionary:extra];
    return [[JLTidalTrack alloc] initWithDictionary:d];
}

// "<kind>/<id>", or "" for no answer.
static std::string answer(uint32_t relation, const std::string &location, JLTidalTrack *known) {
    const auto ref = relatedRef((ts_relation)relation, location, [known](NSString *trackID) -> JLTidalTrack * {
        CHECK_STREQ(trackID, @"123", "asked for the track itself");
        return known;
    });
    return ref ? std::to_string((uint32_t)ref->kind) + "/" + ref->id : std::string();
}

static void testRelated(void) {
    const std::string location = "tidal://track/123";
    JLTidalTrack *full = track(@{@"artist": @{@"id": @7, @"name": @"A"}, @"album": @{@"id": @77, @"title": @"B"}});
    JLTidalTrack *bare = track(@{});

    CHECK(answer(ts_relation_radio, location, full) == "4/radio:track:123", "radio of a known track");
    CHECK(answer(ts_relation_radio, location, nil) == "4/radio:track:123", "radio of an unknown one");
    CHECK(answer(ts_relation_album, location, full) == "1/77", "album known");
    CHECK(answer(ts_relation_artist, location, full) == "2/7", "artist known");
    CHECK(answer(ts_relation_album, location, nil) == "1/of-track:123", "album of an unknown track");
    CHECK(answer(ts_relation_artist, location, nil) == "2/of-track:123", "artist of an unknown track");
    CHECK(answer(ts_relation_album, location, bare) == "1/of-track:123", "a known track without its album's id");
    CHECK(answer(ts_relation_artist, location, bare) == "2/of-track:123", "a known track without its artist's id");
    JLTidalTrack *odd = track(@{@"artist": @{@"id": @"7/x"}});
    CHECK(answer(ts_relation_artist, location, odd) == "2/of-track:123", "an id that isn't digits is not used");

    CHECK(answer(ts_relation_album, "tidal://track/123?q=LOSSLESS", full) == "1/77", "a pinned quality");
    CHECK(answer(3, location, full).empty(), "a relation of a later version");
    for (const char *other : {"", "tidal://", "tidal://track/", "tidal://track/12a", "tidal://album/123",
                              "tidal://artist/123", "https://tidal.com/browse/track/123", "file:///123.flac",
                              "soundcloud://track/123", "123"}) {
        CHECK(answer(ts_relation_radio, other, nil).empty() && answer(ts_relation_album, other, nil).empty(),
              "not a track of this source: '%s'", other);
    }
}

int main(void) {
    @autoreleasepool {
        testNumericID();
        testRadioID();
        testOfTrackID();
        testRelated();
    }
    return testHarnessFinish("Related");
}
