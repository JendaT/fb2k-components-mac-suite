// A cache with room, a full one, entries never overwritten, more tracks than the limit, listed entries kept, duplicates.
#include "tidal/MetadataSeed.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

namespace {

Shared<Track> track(int id, const std::string& title = "list") {
    return std::make_shared<const Track>(Track{.id = std::to_string(id), .title = title});
}

ListOf<Track> tracks(int first, int count) {
    ListOf<Track> out;
    for (int i = 0; i < count; ++i) out.push_back(track(first + i));
    return out;
}

int cachedCount(const TrackCache& cache, int first, int count) {
    int found = 0;
    for (int i = 0; i < count; ++i) found += cache.contains(std::to_string(first + i));
    return found;
}

}

TEST(room) {
    TrackCache cache;
    seedTracks(cache, tracks(1, 10), 50);
    CHECK_EQ(cache.size(), 10u);
    CHECK_EQ(cache.at("1")->id, "1");
    seedTracks(cache, {}, 50);
    CHECK_EQ(cache.size(), 10u);

    // A cached entry stays.
    cache["5"] = track(5, "rich");
    seedTracks(cache, tracks(1, 12), 50);
    CHECK_EQ(cache.at("5")->title, "rich");
    CHECK_EQ(cache.size(), 12u);
}

TEST(full) {
    TrackCache cache;
    seedTracks(cache, tracks(100, 50), 50);
    CHECK_EQ(cache.size(), 50u);
    seedTracks(cache, tracks(1000, 10), 50);
    CHECK_EQ(cache.size(), 50u);
    CHECK_EQ(cachedCount(cache, 1000, 10), 10);
    CHECK_EQ(cachedCount(cache, 100, 50), 40);
}

TEST(listedEntriesStay) {
    TrackCache cache;
    seedTracks(cache, tracks(1, 50), 50);
    seedTracks(cache, tracks(31, 40), 50);
    CHECK_EQ(cachedCount(cache, 31, 40), 40);
    CHECK_EQ(cache.size(), 50u);
}

TEST(moreThanTheLimit) {
    TrackCache cache;
    seedTracks(cache, tracks(1, 5), 50);
    seedTracks(cache, tracks(200, 120), 50);
    CHECK_EQ(cache.size(), 50u);
    CHECK_EQ(cachedCount(cache, 200, 50), 50);
    // Part of them cached: nothing listed is evicted.
    seedTracks(cache, tracks(220, 100), 50);
    CHECK_EQ(cache.size(), 50u);
    CHECK_EQ(cachedCount(cache, 220, 30), 30);
    CHECK_EQ(cachedCount(cache, 250, 20), 20);
}

TEST(duplicatesAndMissingIds) {
    TrackCache cache;
    const ListOf<Track> list = {track(7, "first"), track(7, "second"), std::make_shared<const Track>(), track(8, "x")};
    seedTracks(cache, list, 2);
    CHECK_EQ(cache.size(), 2u);
    CHECK_EQ(cache.at("7")->title, "first");
    CHECK(!cache.contains(""));
}

TEST(singleTracks) {
    TrackCache cache;
    seedTracks(cache, tracks(10, 10), 10);
    cacheTrack(cache, "19", track(19, "rich"), 100);
    CHECK_EQ(cache.size(), 10u);
    CHECK_EQ(cache.at("19")->title, "rich");
    // Full: half goes, then the new one comes in.
    cacheTrack(cache, "50", track(50), 10);
    CHECK_EQ(cache.size(), 6u);
    CHECK(cache.contains("50"));
    // Kept under the id that was asked for.
    cacheTrack(cache, "51", track(52), 10);
    CHECK_EQ(cache.at("51")->id, "52");
    cacheTrack(cache, "51", nullptr, 10);
    cacheTrack(cache, "unknown", nullptr, 10);
    CHECK_EQ(cache.size(), 6u);
    CHECK_EQ(kTrackCacheLimit, 500u);
}
