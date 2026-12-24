//
//  MetadataSeedTests.mm
//  foo_jl_tidal_mac
//
//  JLTidalSeedTracks: a cache with room, a full one, entries never
//  overwritten, more tracks than the limit, listed entries kept, duplicates.
//

#import <Foundation/Foundation.h>
#import "../src/Core/MetadataSeed.h"
#include "TestHarness.h"

static JLTidalTrack *track(NSInteger trackID, NSString *title) {
    return [[JLTidalTrack alloc] initWithDictionary:@{@"id": @(trackID), @"title": title}];
}

static NSArray<JLTidalTrack *> *tracks(NSInteger first, NSInteger count) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSInteger i = 0; i < count; ++i) [out addObject:track(first + i, @"list")];
    return out;
}

static NSString *key(NSInteger trackID) {
    return [NSString stringWithFormat:@"%ld", (long)trackID];
}

static NSUInteger cachedCount(NSDictionary *cache, NSInteger first, NSInteger count) {
    NSUInteger found = 0;
    for (NSInteger i = 0; i < count; ++i) {
        if (cache[key(first + i)]) ++found;
    }
    return found;
}

int main(void) {
    @autoreleasepool {
        // Room for all.
        NSMutableDictionary<NSString *, JLTidalTrack *> *cache = [NSMutableDictionary dictionary];
        JLTidalSeedTracks(cache, tracks(1, 10), 50);
        CHECK_EQ(cache.count, 10u, "room: all stored (%lu)", (unsigned long)cache.count);
        CHECK_STREQ(cache[@"1"].trackID, @"1", "room: stored under its id");
        JLTidalSeedTracks(cache, @[], 50);
        CHECK_EQ(cache.count, 10u, "no tracks: unchanged");

        // Never overwritten.
        cache[@"5"] = track(5, @"rich");
        JLTidalSeedTracks(cache, tracks(1, 12), 50);
        CHECK_STREQ(cache[@"5"].title, @"rich", "overwrite: the cached entry stays");
        CHECK_EQ(cache.count, 12u, "overwrite: the two new ones stored");

        // Full: just enough evicted, all new ones stored.
        [cache removeAllObjects];
        JLTidalSeedTracks(cache, tracks(100, 50), 50);
        CHECK_EQ(cache.count, 50u, "full: filled to the limit");
        JLTidalSeedTracks(cache, tracks(1000, 10), 50);
        CHECK_EQ(cache.count, 50u, "full: still at the limit (%lu)", (unsigned long)cache.count);
        CHECK_EQ(cachedCount(cache, 1000, 10), 10u, "full: the new tracks are in");
        CHECK_EQ(cachedCount(cache, 100, 50), 40u, "full: ten old ones evicted, no more");

        // Listed entries are not evicted for the others in the same list.
        [cache removeAllObjects];
        JLTidalSeedTracks(cache, tracks(1, 50), 50);
        JLTidalSeedTracks(cache, tracks(31, 40), 50);  // 31-50 cached, 51-70 new
        CHECK_EQ(cachedCount(cache, 31, 40), 40u, "listed: old and new ones of the list are in");
        CHECK_EQ(cache.count, 50u, "listed: at the limit");

        // More tracks than the limit: the first ones.
        [cache removeAllObjects];
        JLTidalSeedTracks(cache, tracks(1, 5), 50);
        JLTidalSeedTracks(cache, tracks(200, 120), 50);
        CHECK_EQ(cache.count, 50u, "many: at the limit (%lu)", (unsigned long)cache.count);
        CHECK_EQ(cachedCount(cache, 200, 50), 50u, "many: the first 50 of the list");

        // More than the limit, part of them cached: nothing listed is evicted.
        JLTidalSeedTracks(cache, tracks(220, 100), 50);  // 220-249 cached
        CHECK_EQ(cache.count, 50u, "overlap: at the limit");
        CHECK_EQ(cachedCount(cache, 220, 30), 30u, "overlap: the cached ones stay");
        CHECK_EQ(cachedCount(cache, 250, 20), 20u, "overlap: the next ones fill the rest");

        // The same id twice: once, the first one.
        [cache removeAllObjects];
        JLTidalSeedTracks(cache, @[track(7, @"first"), track(7, @"second"), track(8, @"x")], 2);
        CHECK_EQ(cache.count, 2u, "duplicates: counted once");
        CHECK_STREQ(cache[@"7"].title, @"first", "duplicates: the first one");
    }
    return testHarnessFinish("MetadataSeed");
}
