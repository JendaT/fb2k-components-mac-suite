//
//  ArtSizeTests.cpp
//  foo_simplaylist_mac
//
//  What size a cover is decoded to, how a key says so, what stands in for it, and when a panel whose size
//  is changing asks.
//

#include "TestHarness.h"
#include "simplaylist/ArtSize.h"

#include <cmath>
#include <limits>

using namespace jl::simplaylist;

using namespace jl::simplaylist::art;

int main() {
    {
        g_context = "artDecodePixels";
        const struct {
            double points;
            double scale;
            int pixels;
            const char *what;
        } kCases[] = {
            {64, 2, 128, "the default at 2x"},
            {64, 1, 64, "and at 1x"},
            {154, 2, 308, "154 pt"},
            {148, 2, 296, "inline's rows"},
            {65, 2, 130, "every point is its own size"},
            {63.5, 2, 127, "a fraction of a point"},
            {63.25, 2, 127, "rounded to the nearest, not up"},
            {63.2, 2, 126, "and down"},
            {32, 1, 32, "the smallest a panel draws"},
            {1, 1, 32, "below it"},
            {256, 2, 512, "the store's size"},
            {257, 2, 512, "past it, drawn up"},
            {300, 2, 512, "the slider's top"},
            {300, 1, 300, "which at 1x fits"},
            {1000, 3, 512, "far past it"},
            {100, 1.5, 150, "a scale that isn't whole"},
        };
        for (const auto &c : kCases) CHECK_EQ(artDecodePixels(c.points, c.scale), c.pixels, c.what);

        const double notANumber = std::numeric_limits<double>::quiet_NaN();
        CHECK_EQ(artDecodePixels(64, 0), 64, "no window counts as 1x");
        CHECK_EQ(artDecodePixels(200, 0), 200, "no window, more points");
        CHECK_EQ(artDecodePixels(64, -2), 64, "a negative scale counts as 1x");
        CHECK_EQ(artDecodePixels(200, notANumber), 200, "so does no number");
        CHECK_EQ(artDecodePixels(0, 2), kArtMinPixels, "no points");
        CHECK_EQ(artDecodePixels(-10, 2), kArtMinPixels, "negative points");
        CHECK_EQ(artDecodePixels(notANumber, 2), kArtMinPixels, "points that are no number");
        CHECK_EQ(artDecodePixels(std::numeric_limits<double>::infinity(), 2), kArtMaxPixels, "endless points");
    }
    {
        g_context = "what's decoded is what's drawn, up to the store's size";
        for (const double scale : {1.0, 2.0, 3.0}) {
            for (double points = 32; points <= 600; points += 0.5) {
                const int pixels = artDecodePixels(points, scale);
                const double drawn = artDrawnPixels(points, scale);
                CHECK(pixels >= kArtMinPixels && pixels <= kArtMaxPixels, "in bounds");
                if (drawn <= kArtMaxPixels) {
                    CHECK_EQ(pixels, (int)drawn, "1:1");
                } else {
                    CHECK_EQ(pixels, kArtMaxPixels, "drawn up from the largest");
                }
                // The side a rect gets, which is what makes the draw 1:1.
                const double side = drawn / scale;
                CHECK(std::fabs(side * scale - drawn) < 1e-9, "the rect's side is whole device pixels");
                CHECK(std::fabs(side - points) * scale <= 0.5 + 1e-9, "and at most half a pixel from what was asked");
            }
        }
    }
    {
        g_context = "artDrawnPixels";
        CHECK(artDrawnPixels(300, 2) == 600, "isn't capped");
        CHECK(artDrawnPixels(32, 0) == 32, "no window counts as 1x");
    }
    {
        g_context = "artColumnX";
        const struct {
            double column;
            double side;
            double x;
            const char *what;
        } kCases[] = {
            {80, 64, 8, "centred"},
            {200, 128, 36, "with room to spare"},
            {76, 64, 6, "the gap exactly"},
            {70, 64, 6, "narrower: the gap, not centred"},
            {40, 64, 6, "a column narrower than the cover"},
        };
        for (const auto &c : kCases) CHECK(std::fabs(artColumnX(c.column, c.side) - c.x) < 1e-9, c.what);
    }
    {
        g_context = "artColumnReach";
        const struct {
            double column;
            double side;
            double reach;
            const char *what;
        } kCases[] = {
            {80, 64, 80, "a cover in its column: the column"},
            {200, 128, 200, "a wide column"},
            {78, 64, 78, "its right edge and the pixel move still inside"},
            {76, 64, 76, "right up to the gap, with room for the move"},
            {70, 64, 71, "narrower: the cover's right edge, and a point for the moves"},
            {40, 64, 71, "a column narrower than the cover: the same"},
            {80, 512, 519, "the largest cover"},
        };
        for (const auto &c : kCases) CHECK(std::fabs(artColumnReach(c.column, c.side) - c.reach) < 1e-9, c.what);

        // What the draw does for any cover up to the largest: nothing it can land on goes past the reach.
        for (const double column : {0.0, 40.0, 64.0, 70.0, 76.0, 80.0, 128.0, 200.0, 300.5}) {
            for (const double largest : {32.0, 64.0, 65.0, 128.0, 154.0, 512.0}) {
                for (double side = 32; side <= largest; side += 1) {
                    for (const double scale : {1.0, 2.0, 3.0}) {
                        const double corner = artOnWholePixels(artColumnX(column, side), scale);
                        const double drawn = artDrawnPixels(side, scale) / scale;
                        CHECK(corner + drawn <= artColumnReach(column, largest) + 1e-9, "no cover goes past the reach");
                    }
                }
            }
        }
    }
    {
        g_context = "artOnWholePixels";
        const struct {
            double coordinate;
            double scale;
            double whole;
            const char *what;
        } kCases[] = {
            {6, 1, 6, "whole at 1x"},
            {6.5, 1, 7, "half a pixel at 1x, as an odd gap centres to"},
            {6.25, 1, 6, "down at 1x"},
            {6.5, 2, 6.5, "and a whole pixel at 2x"},
            {6.25, 2, 6.5, "a quarter point at 2x is half a pixel"},
            {6.2, 2, 6, "down at 2x"},
            {-6.5, 1, -7, "the far side of the view's origin"},
            {6.5, 0, 7, "no window counts as 1x"},
            {6.5, -1, 7, "and a negative scale"},
            {0, 2, 0, "zero"},
            {100.25, 3, 100.33333333333333, "at 3x"},
        };
        for (const auto &c : kCases) CHECK(std::fabs(artOnWholePixels(c.coordinate, c.scale) - c.whole) < 1e-9, c.what);

        for (const double scale : {1.0, 2.0}) {
            for (double coordinate = -50; coordinate <= 50; coordinate += 0.125) {
                const double whole = artOnWholePixels(coordinate, scale) * scale;
                CHECK(whole == std::round(whole), "whole device pixels");
                CHECK(std::fabs(whole - coordinate * scale) <= 0.5, "and the nearest");
            }
        }
    }
    {
        g_context = "keys";
        CHECK(artSizeKey("mac-volume://u/a.flac", 128) == "mac-volume://u/a.flac#128", "the form");
        const struct {
            const char *path;
            int pixels;
        } kRoundTrips[] = {
            {"mac-volume://u/a.flac", 128},
            {"file:///Music/Album #1/01 #2.flac", 308},  // A # of its own
            {"file:///Music/#/#", 64},
            {"#", 512},
            {"", 96},
            {"file:///Music/Cafe\xCC\x81/a.flac", 512},  // Decomposed, and it stays that way
            {"file:///Music/a%20b/100%.flac", 257},
        };
        for (const auto &c : kRoundTrips) {
            const std::string key = artSizeKey(c.path, c.pixels);
            CHECK(artKeyCover(key) == c.path, c.path);
            CHECK_EQ(artKeyPixels(key), c.pixels, c.path);
        }
        CHECK(artSizeKey("a", 128) != artSizeKey("a", 192), "a size has its own key");
        CHECK(artSizeKey("a#1", 28) != artSizeKey("a", 128), "and a path can't pass for another");
    }
    {
        g_context = "a key that isn't one";
        CHECK(artKeyCover("no-mark") == "no-mark", "the path is all of it");
        CHECK_EQ(artKeyPixels("no-mark"), 512, "no mark");
        CHECK_EQ(artKeyPixels("a#"), 512, "nothing after it");
        CHECK_EQ(artKeyPixels("a#12x"), 512, "not all digits");
        CHECK_EQ(artKeyPixels("a#-5"), 512, "negative");
        CHECK_EQ(artKeyPixels("a#0"), 512, "zero");
        CHECK_EQ(artKeyPixels("a#99999999999999"), 512, "too long to be a size");
        CHECK_EQ(artKeyPixels("a#2147483648"), 512, "past an int");
        CHECK_EQ(artKeyPixels("a#2147483647"), 2147483647, "an int's last");
        CHECK_EQ(artKeyPixels("a#+5"), 512, "a plus sign");
    }
    {
        g_context = "the sizes in use";
        std::vector<int> sizes;
        artAddSize(sizes, 308);
        CHECK((sizes == std::vector<int>{308}), "the first");
        artAddSize(sizes, 128);
        artAddSize(sizes, 512);
        artAddSize(sizes, 296);
        CHECK((sizes == std::vector<int>{128, 296, 308, 512}), "smallest first");
        artAddSize(sizes, 308);
        artAddSize(sizes, 128);
        artAddSize(sizes, 512);
        CHECK((sizes == std::vector<int>{128, 296, 308, 512}), "once each");
        std::vector<int> every;
        for (int pixels = kArtMaxPixels; pixels >= kArtMinPixels; pixels--) artAddSize(every, pixels);
        for (int pixels = kArtMinPixels; pixels <= kArtMaxPixels; pixels++) artAddSize(every, pixels);
        CHECK_EQ(every.size(), kArtMaxPixels - kArtMinPixels + 1, "it can't outgrow the sizes there are");
    }
    {
        g_context = "stand-ins";
        const std::vector<int> sizes{96, 128, 192, 308, 512};
        CHECK((artStandInSizes(sizes, 128) == std::vector<int>{192, 308, 512, 96}), "above, then below");
        CHECK((artStandInSizes(sizes, 96) == std::vector<int>{128, 192, 308, 512}), "at the bottom");
        CHECK((artStandInSizes(sizes, 512) == std::vector<int>{308, 192, 128, 96}), "at the top");
        CHECK((artStandInSizes(sizes, 200) == std::vector<int>{308, 512, 192, 128, 96}), "a size that's not in use yet");
        CHECK((artStandInSizes(sizes, 40) == std::vector<int>{96, 128, 192, 308, 512}), "below them all");
        CHECK((artStandInSizes(sizes, 513) == std::vector<int>{512, 308, 192, 128, 96}), "above them all");
        CHECK(artStandInSizes({}, 128).empty(), "nothing in use");
        CHECK(artStandInSizes({128}, 128).empty(), "only the wanted one");
        for (const int wanted : sizes) {
            const std::vector<int> order = artStandInSizes(sizes, wanted);
            CHECK_EQ(order.size(), sizes.size() - 1, "all the others");
            CHECK(std::find(order.begin(), order.end(), wanted) == order.end(), "never the wanted one");
        }
    }
    {
        // { size drawn, at, seconds left, or 0 to ask }. Each table is one panel from its first draw.
        struct Draw {
            int pixels;
            double at;
            double left;
            const char *what;
        };
        const struct {
            const char *name;
            std::vector<Draw> draws;
        } kTables[] = {
            {"a panel that never changes asks every time",
             {{308, 100.000, 0, "the first size asks at once"},
              {308, 100.001, 0, "the next draw"},
              {308, 500.000, 0, "much later"}}},
            {"one change",
             {{128, 10.000, 0, "first"},
              {308, 20.000, 0.150, "a new size holds"},
              {308, 20.100, 0.050, "another draw doesn't restart it"},
              {308, 20.149, 0.001, "nearly"},
              {308, 20.150, 0, "held, so it asks"},
              {308, 20.151, 0, "and goes on asking"},
              {308, 90.000, 0, "from then on"}}},
            {"a slider dragged",
             {{128, 10.000, 0, "first"},
              {130, 20.000, 0.150, "a step"},
              {132, 20.050, 0.150, "a step starts it over"},
              {134, 20.100, 0.150, "and another"},
              {136, 20.149, 0.150, "and another, just in time"},
              {136, 20.200, 0.099, "it stops"},
              {136, 20.299, 0, "held"}}},
            {"and back to where it was",
             {{128, 10.000, 0, "first"},
              {130, 20.000, 0.150, "a step"},
              {128, 20.050, 0.150, "back is a change like any other"},
              {128, 20.200, 0, "held"}}},
            {"nothing drawn while it would have held",
             {{128, 10.000, 0, "first"},
              {308, 20.000, 0.150, "a step"},
              {308, 25.000, 0, "the next draw is long after"},
              {512, 25.000, 0.150, "a change straight after that holds again"}}},
            {"a size that changes on the very next draw",
             {{128, 10.000, 0, "first"},
              {308, 10.000, 0.150, "even at no time at all"}}},
        };
        for (const auto &table : kTables) {
            g_context = table.name;
            ArtSizeHold hold;
            CHECK(!hold.holding(), "before any draw");
            for (const Draw &draw : table.draws) {
                const double left = hold.draw(draw.pixels, draw.at);
                CHECK(std::fabs(left - draw.left) < 1e-9, draw.what);
                CHECK(hold.holding() == (draw.left > 0), draw.what);
            }
        }
    }

    TEST_MAIN_END();
}
