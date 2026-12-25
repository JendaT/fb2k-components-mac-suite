#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#import "../src/Core/CloudTrack.h"

static CloudTrack* track(NSString* address, double duration) {
    return [[CloudTrack alloc] initWithTitle:@"T" artist:@"A" webURL:address duration:duration trackId:@"1" thumbnailURL:nil];
}

static std::string durationText(double seconds) {
    return track(@"", seconds).formattedDuration.UTF8String;
}

static std::string internalURL(NSString* address) {
    return track(address, 1).internalURL.UTF8String;
}

TEST(formattedDuration) {
    CHECK_EQ(durationText(0), "--:--");
    CHECK_EQ(durationText(-5), "--:--");
    CHECK_EQ(durationText(0.4), "0:00");
    CHECK_EQ(durationText(59.9), "0:59");
    CHECK_EQ(durationText(60), "1:00");
    CHECK_EQ(durationText(187), "3:07");
    CHECK_EQ(durationText(3599.999), "59:59");
    CHECK_EQ(durationText(3600), "1:00:00");
    CHECK_EQ(durationText(3723), "1:02:03");
    CHECK_EQ(durationText(360000), "100:00:00");
}

TEST(internalAddress) {
    CHECK_EQ(internalURL(@"https://soundcloud.com/dj-one/set-one"), "soundcloud://dj-one/set-one");
    // What isn't a track keeps its web address.
    CHECK_EQ(internalURL(@"https://soundcloud.com/dj-one"), "https://soundcloud.com/dj-one");
    CHECK_EQ(internalURL(@"https://example.com/a/b"), "https://example.com/a/b");
    CHECK_EQ(internalURL(@""), "");
}
