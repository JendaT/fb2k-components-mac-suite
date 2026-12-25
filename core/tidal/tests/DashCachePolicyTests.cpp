//
//  DashCachePolicyTests.cpp
//
//  Unit tests for the DASH prefetch cache helpers: segment-URL generation
//  ($Number$ substitution over 0..count-1) and byte-capped LRU eviction.
//

#include "tidal/DashCachePolicy.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(segmentUrls) {
    const char* const media = "https://cdn.tidal.com/seg/$Number$.mp4?token=abc";
    const auto urls = dashSegmentUrls(media, 3);
    CHECK_EQ(urls.size(), 3);
    if (urls.size() != 3) return;
    CHECK_EQ(urls[0], "https://cdn.tidal.com/seg/0.mp4?token=abc");  // segment 0 is the init segment
    CHECK_EQ(urls[1], "https://cdn.tidal.com/seg/1.mp4?token=abc");
    CHECK_EQ(urls[2], "https://cdn.tidal.com/seg/2.mp4?token=abc");

    // Substitutes every occurrence (Tidal templates only have one, but be safe)
    const auto multi = dashSegmentUrls("a/$Number$/b/$Number$", 2);
    CHECK_EQ(multi.size(), 2);
    CHECK_EQ(multi.empty() ? "" : multi.back(), "a/1/b/1");

    // Degenerate inputs
    CHECK_EQ(dashSegmentUrls(media, 0).size(), 0);
    CHECK_EQ(dashSegmentUrls(media, -5).size(), 0);
    CHECK_EQ(dashSegmentUrls("no placeholder", 3).size(), 0);
    CHECK_EQ(dashSegmentUrls("", 3).size(), 0);

    CHECK(dashSegmentUrls("$Number$", 2) == (std::vector<std::string>{"0", "1"}));
    CHECK(dashSegmentUrls("$Number$$Number$x", 1) == std::vector<std::string>{"00x"});
    // A placeholder whose last character carries a combining mark is another character.
    CHECK_EQ(dashSegmentUrls("a$Number$\xCC\x81", 1).size(), 0);
}

TEST(eviction) {
    using Keys = std::vector<std::string>;
    const std::vector<CachedBlob> blobs = {{"a", 100}, {"b", 100}, {"c", 100}};
    CHECK_EQ(evictionKeys(blobs, 1000).size(), 0);            // under cap evicts nothing
    CHECK(evictionKeys(blobs, 250) == Keys{"a"});             // over cap: oldest first until fitting
    CHECK(evictionKeys(blobs, 150) == (Keys{"a", "b"}));      // tighter cap evicts more, still oldest first

    // Never evicts the last (newest) entry even if it alone exceeds the cap
    CHECK_EQ(evictionKeys({{"only", 999}}, 10).size(), 0);
    CHECK(evictionKeys({{"a", 100}, {"b", 100}, {"c", 999}}, 10) == (Keys{"a", "b"}));

    CHECK_EQ(evictionKeys(blobs, 300).size(), 0);             // exactly at cap: the cap is inclusive
    CHECK_EQ(evictionKeys({}, 0).size(), 0);
}
