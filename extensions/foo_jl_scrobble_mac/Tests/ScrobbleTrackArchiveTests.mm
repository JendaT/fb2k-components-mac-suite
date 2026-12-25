//
//  ScrobbleTrackArchiveTests.mm
//  foo_jl_scrobble_mac
//
//  The file with the plays that wait to be sent. fixtures/queue_1.4.1.plist
//  was written by the code of release 1.4.1; it has to stay readable, and what
//  is written has to stay the same for that release. What a track's values mean
//  is tested in core/scrobble/tests.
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

// Each track's coded values, with references to other objects followed
static NSArray<NSDictionary *> *codedTracks(NSData *data) {
    NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
    NSArray *objects = plist[@"$objects"];
    // The type of a reference is private; its description ends with the index: "...{value = 7}"
    id (^followed)(id) = ^id(id value) {
        NSString *text = [value description];
        NSRange at = [text rangeOfString:@"{value = "];
        return at.length ? objects[[text substringFromIndex:NSMaxRange(at)].integerValue] : value;
    };
    NSMutableArray *tracks = [NSMutableArray array];
    for (id object in objects) {
        if (![object isKindOfClass:[NSDictionary class]] || !object[@"submissionId"]) continue;
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (NSString *key in object) values[key] = followed(object[key]);
        values[@"$class"] = values[@"$class"][@"$classname"];
        [tracks addObject:values];
    }
    return tracks;
}

// The queue keeps the core's tracks; ScrobbleTrack is only on the way to the file.
TEST(writes_the_same_values_from_the_core) {
    @autoreleasepool {
        NSData *data = fixture();
        NSMutableArray<ScrobbleTrack *> *tracks = [NSMutableArray array];
        for (ScrobbleTrack *t in tracksIn(data)) [tracks addObject:[ScrobbleTrack trackWithCoreTrack:t.coreTrack]];
        NSArray<NSDictionary *> *released = codedTracks(data);
        CHECK_EQ(released.count, 3);
        CHECK_EQ(released.firstObject.count, 13);           // twelve values and the class
        CHECK([released.firstObject[@"artist"] isEqual:@"Vela Norn & Co"]);
        CHECK([released.firstObject[@"$class"] isEqual:@"ScrobbleTrack"]);
        CHECK([codedTracks(archived(tracks)) isEqual:released]);
    }
}

TEST(scrobble_track) {
    @autoreleasepool {
        ScrobbleTrack *t = [[ScrobbleTrack alloc] initWithArtist:@"A" title:@"T" duration:180];
        CHECK(t.isValid);
        CHECK_EQ(t.submissionId.length, 36);
        CHECK([t.displayDescription isEqualToString:@"A - T"]);
        t.timestamp = 1751000000;
        CHECK([t.deduplicationKey isEqualToString:@"A|T|1751000000"]);
        t.timestamp = static_cast<int64_t>(time(nullptr)) + 3600;       // isValid reads the wall clock
        CHECK(!t.isValid);
        CHECK(![[ScrobbleTrack alloc] init].isValid);
    }
}

TEST(every_field_reaches_the_core_and_back) {
    @autoreleasepool {
        jl::scrobble::Track track;
        track.artist = "Ko\u017Eich";
        track.title = "\U0001F3B5";
        track.album = "";
        track.trackNumber = -1;
        track.musicBrainzId = "id";
        track.duration = 222;
        track.timestamp = 1751000000;
        track.submissionId = "X1";
        track.status = jl::scrobble::Track::Status::Failed;
        track.retryCount = 4;
        CHECK([ScrobbleTrack trackWithCoreTrack:track].coreTrack == track);
        track.album.reset();
        track.albumArtist = "R\u016Fzn\u00ED";
        track.lastError = "e";
        CHECK([ScrobbleTrack trackWithCoreTrack:track].coreTrack == track);
        CHECK([[ScrobbleTrack trackWithCoreTrack:track] copy] != nil);
        CHECK([[[ScrobbleTrack trackWithCoreTrack:track] copy] coreTrack] == track);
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
