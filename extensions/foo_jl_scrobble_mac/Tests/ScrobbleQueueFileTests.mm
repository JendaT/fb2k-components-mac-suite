//
//  ScrobbleQueueFileTests.mm
//  foo_jl_scrobble_mac
//
//  The queue and its file: what release 1.4.1 saved is loaded, sent and
//  saved again. The file is a copy in a temporary folder.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Services/ScrobbleQueueFile.h"

#include "Bridge.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using jl::scrobble::QueueStore, jl::scrobble::Track;

static std::unique_ptr<QueueStore> queueIn(NSString *path) {
    const auto clock = std::make_shared<jl::ManualClock>(jl::WallTime(std::chrono::seconds((int64_t)NSDate.date.timeIntervalSince1970)));
    return std::make_unique<QueueStore>(clock, std::make_shared<jl::ManualExecutor>(clock), std::make_shared<ScrobbleQueueFile>(path));
}

static NSString *temporaryFile() {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"jl_scrobble_" stringByAppendingString:NSUUID.UUID.UUIDString]];
}

static std::string titles(const std::vector<Track> &tracks) {
    std::string all;
    for (const Track &t : tracks) all += (all.empty() ? "" : "|") + t.title;
    return all;
}

static const char *const kSaved = "Glass Tide|Dva b\u0159ehy \U0001F3B5|e\u0301t\u00E9";

TEST(saved_queue_survives) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([NSFileManager.defaultManager copyItemAtPath:@JL_FIXTURES "/queue_1.4.1.plist" toPath:path error:nil]);
        const auto cache = queueIn(path);
        cache->load();
        CHECK_EQ(cache->pendingCount(), 3);
        CHECK_EQ(titles(cache->pending()), std::string(kSaved));

        // A batch that fails goes back to the front, in order
        const std::vector<Track> batch = cache->dequeue(2);
        CHECK_EQ(batch.size(), 2);
        CHECK_EQ(cache->inFlightCount(), 2);
        cache->requeue(batch);
        CHECK_EQ(cache->inFlightCount(), 0);

        cache->saveNow();
        const auto next = queueIn(path);
        next->load();
        const std::vector<Track> tracks = next->pending();
        CHECK_EQ(titles(tracks), std::string(kSaved));
        CHECK_EQ(tracks.front().submissionId, "6F1C2A10-0000-4000-8000-000000000001");
        CHECK_EQ(tracks.back().retryCount, 2);
        CHECK(tracks.back().lastError == "Rate limit exceeded");
        CHECK(!tracks.back().album);

        // One is sent, one is deleted by the user, one stays
        next->markSubmitted(next->dequeue(1));
        next->remove({"6F1C2A10-0000-4000-8000-000000000002"});
        next->saveNow();
        const auto last = queueIn(path);
        last->load();
        CHECK_EQ(titles(last->pending()), std::string("e\u0301t\u00E9"));

        // An empty queue has no file
        last->markSubmitted(last->dequeue(50));
        last->saveNow();
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:path]);
    }
}

TEST(new_plays) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        const auto cache = queueIn(path);
        cache->load();
        CHECK_EQ(cache->pendingCount(), 0);

        ScrobbleTrack *track = [[ScrobbleTrack alloc] initWithArtist:@"Vela Norn" title:@"Glass Tide" duration:222];
        CHECK(!cache->isDuplicate(track.coreTrack));
        cache->enqueue(track.coreTrack);
        track.title = @"Changed";                           // the queue has its own copy
        CHECK_EQ(titles(cache->pending()), std::string("Glass Tide"));
        track.title = @"Glass Tide";
        CHECK(cache->isDuplicate(track.coreTrack));
        cache->enqueue(Track());  // not valid
        CHECK_EQ(cache->pendingCount(), 1);
        cache->markSubmitted(cache->dequeue(1));
        CHECK(cache->isDuplicate(track.coreTrack));
    }
}

// Only waiting tracks are saved, as in the releases: a batch still being sent
// at quit is missing from the file.
TEST(batch_in_flight_is_not_saved) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([NSFileManager.defaultManager copyItemAtPath:@JL_FIXTURES "/queue_1.4.1.plist" toPath:path error:nil]);
        const auto cache = queueIn(path);
        cache->load();
        CHECK_EQ(cache->dequeue(2).size(), 2);
        cache->saveNow();
        CHECK_EQ(cache->inFlightCount(), 2);

        const auto next = queueIn(path);
        next->load();
        CHECK_EQ(titles(next->pending()), std::string("e\u0301t\u00E9"));
        CHECK_EQ(next->inFlightCount(), 0);
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    }
}

// A file that can't be read is deleted, as in the releases
TEST(damaged_file) {
    @autoreleasepool {
        NSString *path = temporaryFile();
        CHECK([[@"damaged" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES]);
        const auto cache = queueIn(path);
        cache->load();
        CHECK_EQ(cache->pendingCount(), 0);
        CHECK(![NSFileManager.defaultManager fileExistsAtPath:path]);
    }
}
