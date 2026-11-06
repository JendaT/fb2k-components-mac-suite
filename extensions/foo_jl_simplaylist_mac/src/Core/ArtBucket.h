//
//  ArtBucket.h
//  foo_simplaylist_mac
//
//  What size a cover is decoded to in memory, and the key it's held under at that size. A panel draws its
//  covers at one size, so pixels beyond that are memory nobody sees. Sizes come in a few buckets, so art
//  that grows by a point doesn't decode everything again. The largest is what the local store holds of a
//  cover, as nothing has more pixels than that to give.
//
//  No I/O and no SDK.
//

#pragma once

#include <array>
#include <charconv>
#include <string>
#include <string_view>
#include <vector>

namespace simplaylist::art {

// In pixels, smallest first.
inline constexpr std::array<int, 7> kArtBuckets = {64, 96, 128, 192, 256, 384, 512};

// The smallest bucket that fills this many points at this backing scale, or the largest if none
// does. A view with no window has a scale of 0, which counts as 1.
inline int decodeBucket(double points, double scale) {
    const double pixels = points * (scale > 0 ? scale : 1.0);
    for (const int bucket : kArtBuckets) {
        if (!(pixels > bucket)) return bucket;
    }
    return kArtBuckets.back();
}

// A cover at a size: which cover (artStoreKey in ArtStore.h), a #, and the bucket. What's known about
// missing art goes by the cover alone, as a track with no art has none at any size.
inline std::string artBucketKey(std::string_view cover, int bucket) {
    std::string key(cover);
    key.push_back('#');
    key.append(std::to_string(bucket));
    return key;
}

// A cover can hold a # of its own, so a key is read from its last one.
inline std::string_view artKeyCover(std::string_view key) {
    const size_t mark = key.rfind('#');
    return mark == std::string_view::npos ? key : key.substr(0, mark);
}

// Keys come from artBucketKey. One that doesn't read as that gets the largest bucket, which costs
// memory where a wrong small size would cost the picture.
inline int artKeyBucket(std::string_view key) {
    const size_t mark = key.rfind('#');
    if (mark == std::string_view::npos) return kArtBuckets.back();
    const char *first = key.data() + mark + 1;
    const char *last = key.data() + key.size();
    int bucket = 0;
    const auto parsed = std::from_chars(first, last, bucket);
    if (parsed.ec != std::errc() || parsed.ptr != last || bucket <= 0) return kArtBuckets.back();
    return bucket;
}

// Where to look for the same cover at another size while the wanted one comes: larger first, nearest
// first, as scaling down loses nothing, then smaller, nearest first.
inline std::vector<int> artStandInBuckets(int wanted) {
    std::vector<int> order;
    order.reserve(kArtBuckets.size());
    for (const int bucket : kArtBuckets) {
        if (bucket > wanted) order.push_back(bucket);
    }
    for (auto bucket = kArtBuckets.rbegin(); bucket != kArtBuckets.rend(); ++bucket) {
        if (*bucket < wanted) order.push_back(*bucket);
    }
    return order;
}

}  // namespace simplaylist::art
