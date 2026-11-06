//
//  ArtBucketTests.cpp
//  foo_simplaylist_mac
//
//  What size a cover is decoded to, and how a key says so.
//

#include "TestHarness.h"
#include "../src/Core/ArtBucket.h"

#include <algorithm>
#include <limits>

using namespace simplaylist::art;

int main() {
    {
        g_context = "decodeBucket";
        const struct {
            double points;
            double scale;
            int bucket;
            const char *what;
        } kCases[] = {
            {64, 2, 128, "the default at 2x"},
            {64, 1, 64, "and at 1x"},
            {65, 2, 192, "rounded up"},
            {63.5, 2, 128, "a fraction of a point"},
            {154, 2, 384, "154 pt"},
            {32, 1, 64, "below the smallest"},
            {1, 1, 64, "far below it"},
            {48, 2, 96, "exactly a bucket"},
            {96, 2, 192, "exactly a bucket"},
            {128, 2, 256, "exactly a bucket"},
            {192, 2, 384, "exactly a bucket"},
            {256, 2, 512, "the largest"},
            {257, 2, 512, "just past it"},
            {300, 2, 512, "the slider's top"},
            {1000, 3, 512, "far past it"},
            {100, 1.5, 192, "a scale that isn't whole"},
        };
        for (const auto &c : kCases) CHECK_EQ(decodeBucket(c.points, c.scale), c.bucket, c.what);

        const double notANumber = std::numeric_limits<double>::quiet_NaN();
        CHECK_EQ(decodeBucket(64, 0), 64, "no window counts as 1x");
        CHECK_EQ(decodeBucket(200, 0), 256, "no window, more points");
        CHECK_EQ(decodeBucket(64, -2), 64, "a negative scale counts as 1x");
        CHECK_EQ(decodeBucket(200, notANumber), 256, "so does no number");
        CHECK_EQ(decodeBucket(0, 2), 64, "no points");
        CHECK_EQ(decodeBucket(-10, 2), 64, "negative points");
        CHECK_EQ(decodeBucket(notANumber, 2), 64, "points that are no number");
        CHECK_EQ(decodeBucket(std::numeric_limits<double>::infinity(), 2), 512, "endless points");
    }
    {
        g_context = "a bucket fills what it's chosen for";
        for (double points = 1; points <= 600; points += 0.5) {
            for (const double scale : {1.0, 2.0, 3.0}) {
                const int bucket = decodeBucket(points, scale);
                CHECK(bucket >= std::min(points * scale, 512.0), "large enough");
                for (const int smaller : kArtBuckets) {
                    if (smaller < bucket) CHECK(smaller < points * scale, "and none smaller would do");
                }
            }
        }
    }
    {
        g_context = "keys";
        CHECK(artBucketKey("mac-volume://u/a.flac", 128) == "mac-volume://u/a.flac#128", "the form");
        const struct {
            const char *path;
            int bucket;
        } kRoundTrips[] = {
            {"mac-volume://u/a.flac", 128},
            {"file:///Music/Album #1/01 #2.flac", 384},  // A # of its own
            {"file:///Music/#/#", 64},
            {"#", 512},
            {"", 96},
            {"file:///Music/Cafe\xCC\x81/a.flac", 512},  // Decomposed, and it stays that way
            {"file:///Music/a%20b/100%.flac", 256},
        };
        for (const auto &c : kRoundTrips) {
            const std::string key = artBucketKey(c.path, c.bucket);
            CHECK(artKeyCover(key) == c.path, c.path);
            CHECK_EQ(artKeyBucket(key), c.bucket, c.path);
        }
        CHECK(artBucketKey("a", 128) != artBucketKey("a", 192), "a size has its own key");
        CHECK(artBucketKey("a#1", 28) != artBucketKey("a", 128), "and a path can't pass for another");
    }
    {
        g_context = "a key that isn't one";
        CHECK(artKeyCover("no-mark") == "no-mark", "the path is all of it");
        CHECK_EQ(artKeyBucket("no-mark"), 512, "no mark");
        CHECK_EQ(artKeyBucket("a#"), 512, "nothing after it");
        CHECK_EQ(artKeyBucket("a#12x"), 512, "not all digits");
        CHECK_EQ(artKeyBucket("a#-5"), 512, "negative");
        CHECK_EQ(artKeyBucket("a#0"), 512, "zero");
        CHECK_EQ(artKeyBucket("a#99999999999999"), 512, "too long to be a size");
    }
    {
        g_context = "stand-ins";
        CHECK((artStandInBuckets(128) == std::vector<int>{192, 256, 384, 512, 96, 64}), "above, then below");
        CHECK((artStandInBuckets(64) == std::vector<int>{96, 128, 192, 256, 384, 512}), "at the bottom");
        CHECK((artStandInBuckets(512) == std::vector<int>{384, 256, 192, 128, 96, 64}), "at the top");
        for (const int bucket : kArtBuckets) {
            const std::vector<int> order = artStandInBuckets(bucket);
            CHECK_EQ(order.size(), kArtBuckets.size() - 1, "all the others");
            CHECK(std::find(order.begin(), order.end(), bucket) == order.end(), "never the wanted one");
        }
    }

    TEST_MAIN_END();
}
