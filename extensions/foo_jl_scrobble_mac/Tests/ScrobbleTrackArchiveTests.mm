//
//  ScrobbleTrackArchiveTests.mm
//  foo_jl_scrobble_mac
//
//  The file with the plays that wait to be sent. fixtures/queue_1.4.1.plist
//  was written by the code of release 1.4.1; it has to stay readable, and what
//  is written has to stay the same for that release.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleTrack.h"

#include "common/tests/Check.h"

static NSData *fixture() {
    return [NSData dataWithContentsOfFile:@JL_FIXTURES "/queue_1.4.1.plist"];
}

static NSArray<ScrobbleTrack *> *tracksIn(NSData *data) {
    NSError *error = nil;
    NSSet *classes = [NSSet setWithObjects:[NSArray class], [ScrobbleTrack class], nil];
    NSArray *tracks = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
    CHECK(error == nil);
    return tracks;
}

static NSData *archived(NSArray<ScrobbleTrack *> *tracks) {
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:tracks requiringSecureCoding:YES error:&error];
    CHECK(error == nil);
    return data;
}

TEST(reads_the_released_file) {
    @autoreleasepool {
        NSArray<ScrobbleTrack *> *tracks = tracksIn(fixture());
        CHECK_EQ(tracks.count, 3);
        if (tracks.count != 3) return;

        ScrobbleTrack *t = tracks[0];
        CHECK([t.artist isEqualToString:@"Vela Norn & Co"]);
        CHECK([t.title isEqualToString:@"Glass Tide"]);
        CHECK([t.album isEqualToString:@"Low Water"]);
        CHECK([t.albumArtist isEqualToString:@""]);
        CHECK_EQ(t.trackNumber, 3);
        CHECK_EQ(t.duration, 222);
        CHECK_EQ(t.timestamp, 1751000000);
        CHECK([t.submissionId isEqualToString:@"6F1C2A10-0000-4000-8000-000000000001"]);
        CHECK(t.status == ScrobbleTrackStatusQueued);
        CHECK_EQ(t.retryCount, 0);
        CHECK(t.mbTrackId == nil && t.lastError == nil);
        CHECK(t.isValid);

        t = tracks[1];
        CHECK([t.artist isEqualToString:@"Ko\u017Eich"]);
        CHECK([t.title isEqualToString:@"Dva b\u0159ehy \U0001F3B5"]);
        CHECK([t.album isEqualToString:@""]);
        CHECK([t.albumArtist isEqualToString:@"R\u016Fzn\u00ED"]);

        t = tracks[2];
        CHECK([t.title isEqualToString:@"e\u0301t\u00E9"]);
        CHECK(t.album == nil && t.albumArtist == nil);
        CHECK_EQ(t.trackNumber, -1);
        CHECK(t.status == ScrobbleTrackStatusFailed);
        CHECK_EQ(t.retryCount, 2);
        CHECK([t.lastError isEqualToString:@"Rate limit exceeded"]);
        CHECK([t.mbTrackId isEqualToString:@"0b1d-77"]);
    }
}

TEST(writes_the_same_file) {
    @autoreleasepool {
        NSData *data = fixture();
        CHECK([archived(tracksIn(data)) isEqualToData:data]);
    }
}

TEST(round_trip_of_one_track) {
    @autoreleasepool {
        ScrobbleTrack *t = [[ScrobbleTrack alloc] initWithArtist:@"A" title:@"T" duration:180];
        t.album = @"Al";
        t.trackNumber = 3;
        t.status = ScrobbleTrackStatusFailed;
        t.retryCount = 2;

        NSError *error = nil;
        NSData *data = [NSKeyedArchiver archivedDataWithRootObject:t requiringSecureCoding:YES error:&error];
        CHECK(data != nil && error == nil);
        ScrobbleTrack *r = [NSKeyedUnarchiver unarchivedObjectOfClass:[ScrobbleTrack class] fromData:data error:&error];
        CHECK(r != nil && error == nil);
        CHECK([r.artist isEqualToString:@"A"]);
        CHECK([r.album isEqualToString:@"Al"]);
        CHECK_EQ(r.trackNumber, 3);
        CHECK(r.status == ScrobbleTrackStatusFailed);
        CHECK_EQ(r.retryCount, 2);
        CHECK_EQ(r.timestamp, t.timestamp);
        CHECK([r.submissionId isEqualToString:t.submissionId]);
    }
}
