//
//  ScrobbleCacheTests.mm
//  foo_jl_scrobble_mac
//
//  The queue and its file: what release 1.4.1 saved is loaded, sent and
//  saved again. The file is a copy in a temporary folder.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Services/ScrobbleCache.h"

#include "common/tests/Check.h"

// A cache with a file of its own. Set before the first use, so the real path is never asked for.
static ScrobbleCache *cacheWithFile(NSString *path) {
    ScrobbleCache *cache = [[ScrobbleCache alloc] init];
    [cache setValue:path forKey:@"cachedFilePath"];
    return cache;
}

static NSString *temporaryFile() {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"jl_scrobble_" stringByAppendingString:NSUUID.UUID.UUIDString]];
}

static NSString *titles(NSArray<ScrobbleTrack *> *tracks) {
    return [[tracks valueForKey:@"title"] componentsJoinedByString:@"|"];
}

static NSString *const kSaved = @"Glass Tide|Dva b\u0159ehy \U0001F3B5|e\u0301t\u00E9";

TEST(saved_queue_survives) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([NSFileManager.defaultManager copyItemAtPath:@JL_FIXTURES "/queue_1.4.1.plist" toPath:path error:nil]);
        ScrobbleCache *cache = cacheWithFile(path);
        [cache loadFromDisk];
        CHECK_EQ(cache.pendingCount, 3);
        CHECK([titles(cache.pendingTracks) isEqualToString:kSaved]);

        // A batch that fails goes back to the front, in order
        NSArray<ScrobbleTrack *> *batch = [cache dequeueTracksWithCount:2];
        CHECK_EQ(batch.count, 2);
        CHECK_EQ(cache.inFlightCount, 2);
        [cache requeueTracks:batch];
        CHECK_EQ(cache.inFlightCount, 0);

        [cache saveToDiskNow];
        ScrobbleCache *next = cacheWithFile(path);
        [next loadFromDisk];
        NSArray<ScrobbleTrack *> *tracks = next.pendingTracks;
        CHECK([titles(tracks) isEqualToString:kSaved]);
        CHECK([tracks.firstObject.submissionId isEqualToString:@"6F1C2A10-0000-4000-8000-000000000001"]);
        CHECK_EQ(tracks.lastObject.retryCount, 2);
        CHECK([tracks.lastObject.lastError isEqualToString:@"Rate limit exceeded"]);
        CHECK(tracks.lastObject.album == nil);

        // One is sent, one is deleted by the user, one stays
        [next markTracksAsSubmitted:[next dequeueTracksWithCount:1]];
        [next removeTracksWithSubmissionIds:[NSSet setWithObject:@"6F1C2A10-0000-4000-8000-000000000002"]];
        [next saveToDiskNow];
        ScrobbleCache *last = cacheWithFile(path);
        [last loadFromDisk];
        CHECK([titles(last.pendingTracks) isEqualToString:@"e\u0301t\u00E9"]);

        // An empty queue has no file
        [last markTracksAsSubmitted:[last dequeueTracksWithCount:50]];
        [last saveToDiskNow];
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:path]);
    }
}

TEST(new_plays) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        ScrobbleCache *cache = cacheWithFile(path);
        [cache loadFromDisk];
        CHECK_EQ(cache.pendingCount, 0);

        ScrobbleTrack *track = [[ScrobbleTrack alloc] initWithArtist:@"Vela Norn" title:@"Glass Tide" duration:222];
        CHECK(![cache isDuplicateTrack:track]);
        [cache enqueueTrack:track];
        track.title = @"Changed";                           // the queue has its own copy
        CHECK([titles(cache.pendingTracks) isEqualToString:@"Glass Tide"]);
        track.title = @"Glass Tide";
        CHECK([cache isDuplicateTrack:track]);
        [cache enqueueTrack:[[ScrobbleTrack alloc] init]];  // not valid
        CHECK_EQ(cache.pendingCount, 1);
        [cache markTracksAsSubmitted:[cache dequeueTracksWithCount:1]];
        CHECK([cache isDuplicateTrack:track]);
    }
}

// Only waiting tracks are saved, as in the releases: a batch still being sent
// at quit is missing from the file.
TEST(batch_in_flight_is_not_saved) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([NSFileManager.defaultManager copyItemAtPath:@JL_FIXTURES "/queue_1.4.1.plist" toPath:path error:nil]);
        ScrobbleCache *cache = cacheWithFile(path);
        [cache loadFromDisk];
        CHECK_EQ([cache dequeueTracksWithCount:2].count, 2);
        [cache saveToDiskNow];
        CHECK_EQ(cache.inFlightCount, 2);

        ScrobbleCache *next = cacheWithFile(path);
        [next loadFromDisk];
        CHECK([titles(next.pendingTracks) isEqualToString:@"e\u0301t\u00E9"]);
        CHECK_EQ(next.inFlightCount, 0);
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    }
}

// A file that can't be read is deleted, as in the releases
TEST(damaged_file) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([[@"damaged" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES]);
        ScrobbleCache *cache = cacheWithFile(path);
        [cache loadFromDisk];
        CHECK_EQ(cache.pendingCount, 0);
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:path]);
    }
}
