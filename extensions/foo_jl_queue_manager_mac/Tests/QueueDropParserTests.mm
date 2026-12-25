//
//  QueueDropParserTests.mm
//  foo_jl_queue_manager
//
//  Unit tests for QueueDropParser (SimPlaylist drag payload decoding).
//  Payloads are built with NSKeyedArchiver exactly as SimPlaylist sends
//  them. Foundation-only, compiled standalone; run as a gating phase by
//  Scripts/build.sh.
//

#import "../src/Core/QueueDropParser.h"

#import <Foundation/Foundation.h>
#include <cstdio>

using namespace jl::queue_manager;

using Rows = std::vector<std::size_t>;
using Sent = std::vector<std::uint64_t>;

static int g_failures = 0;
static int g_checks = 0;

static void check(bool condition, const char* name, NSString* detail) {
    g_checks++;
    if (!condition) {
        g_failures++;
        printf("FAIL [%s] %s\n", name, detail.UTF8String ?: "");
    }
}

static NSData* archive(id object) {
    return [NSKeyedArchiver archivedDataWithRootObject:object
                                 requiringSecureCoding:YES
                                                 error:nil];
}

int main() {
    @autoreleasepool {
        // Full payload: sourcePlaylist + indices (+ optional paths)
        {
            NSData* data = archive(@{@"sourcePlaylist": @3,
                                     @"indices": @[@0, @5, @12],
                                     @"paths": @[@"/a.flac", @"/b.flac", @"/c.flac"]});
            const auto req = playlistRowsFromDrag(data);
            check(req.has_value(), "full-payload-decodes", @"nothing read");
            check(req && req->playlist.has_value(), "full-payload-has-playlist", @"");
            check(req && req->playlist == 3, "full-payload-playlist-value", @"");
            check(req && req->rows == Sent({0, 5, 12}), "full-payload-indices", @"");
        }

        // Payload without sourcePlaylist: caller falls back to active playlist
        {
            NSData* data = archive(@{@"indices": @[@1, @2]});
            const auto req = playlistRowsFromDrag(data);
            check(req.has_value(), "no-playlist-decodes", @"nothing read");
            check(req && !req->playlist.has_value(), "no-playlist-flag", @"playlist should be missing");
        }

        // Stale rows past the playlist end are filtered, order preserved
        {
            NSData* data = archive(@{@"sourcePlaylist": @0,
                                     @"indices": @[@9, @2, @10, @0]});
            const auto req = playlistRowsFromDrag(data);
            check(req && req->below(10) == Rows({9, 2, 0}), "filter-stale-rows", @"");
            check(req && req->below(0).empty(), "filter-empty-playlist", @"");
            check(req && req->below(11) == Rows({9, 2, 10, 0}), "filter-all-valid", @"");
        }

        // Invalid payloads are rejected
        {
            check(!playlistRowsFromDrag(nil),
                  "reject-nil-data", @"");
            check(!playlistRowsFromDrag([NSData data]),
                  "reject-empty-data", @"");
            check(!playlistRowsFromDrag([@"garbage" dataUsingEncoding:NSUTF8StringEncoding]),
                  "reject-garbage-data", @"");
            check(!playlistRowsFromDrag(archive(@[@1, @2])),
                  "reject-non-dictionary", @"");
            check(!playlistRowsFromDrag(archive(@{@"sourcePlaylist": @1})),
                  "reject-missing-indices", @"");
            check(!playlistRowsFromDrag(archive(@{@"indices": @[]})),
                  "reject-empty-indices", @"");
            check(!playlistRowsFromDrag(archive(@{@"indices": @"not-an-array"})),
                  "reject-indices-wrong-type", @"");
            check(!playlistRowsFromDrag(archive(@{@"indices": @[@1, @"two"]})),
                  "reject-non-numeric-index", @"");
        }

        // Negative indices wrap to huge unsigned values and must be filtered
        // by the item-count bound (load-bearing for hostile/buggy payloads)
        {
            NSData* data = archive(@{@"indices": @[@(-1), @2]});
            const auto req = playlistRowsFromDrag(data);
            check(req.has_value(), "negative-index-decodes", @"nothing read");
            check(req && req->below(10) == Rows({2}), "negative-index-filtered", @"");
        }

        // Duplicate indices pass through unchanged (caller adds twice)
        {
            NSData* data = archive(@{@"indices": @[@3, @3]});
            const auto req = playlistRowsFromDrag(data);
            check(req && req->below(10) == Rows({3, 3}),
                  "duplicate-indices-preserved", @"");
        }

        // Non-numeric sourcePlaylist degrades to the fallback, not a crash
        {
            NSData* data = archive(@{@"sourcePlaylist": @"three",
                                     @"indices": @[@1]});
            const auto req = playlistRowsFromDrag(data);
            check(req.has_value(), "string-playlist-decodes", @"nothing read");
            check(req && !req->playlist.has_value(), "string-playlist-ignored", @"");
        }
    }

    if (g_failures) {
        printf("QueueDropParserTests: %d/%d checks FAILED\n", g_failures, g_checks);
        return 1;
    }
    printf("QueueDropParserTests: all %d checks passed\n", g_checks);
    return 0;
}
