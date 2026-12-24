//
//  ArtColumnMarksTests.cpp
//  foo_simplaylist_mac
//
//  What a redraw of the art column marks, in view and outside it.
//

#include "TestHarness.h"
#include "simplaylist/ArtColumnMarks.h"

#include <cmath>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::art;

namespace {

bool sameRect(const ArtMarkRect &a, const ArtMarkRect &b) {
    return std::fabs(a.x - b.x) < 1e-9 && std::fabs(a.y - b.y) < 1e-9 && std::fabs(a.width - b.width) < 1e-9 &&
           std::fabs(a.height - b.height) < 1e-9;
}

bool wholePixels(double value, double scale) {
    return std::fabs(value * scale - std::round(value * scale)) < 1e-9;
}

}  // namespace

int main() {
    {
        g_context = "artColumnRightEdge";
        const struct {
            double column;
            double side;
            double scale;
            double right;
            const char *what;
        } kCases[] = {
            {80, 64, 2, 80, "the column"},
            {80, 64, 1, 80, "at 1x too"},
            {80.5, 64, 2, 80.5, "half a point is a whole pixel at 2x"},
            {80.25, 64, 2, 80, "a fractional width stops at the pixel before it"},
            {80.75, 64, 1, 80, "at 1x too"},
            {80.4, 64, 3, 80.333333333333, "and at 3x"},
            {80.25, 64, 0, 80, "no window counts as 1x"},
            {40, 64, 2, 71, "a cover wider than its column: all of it"},
            {40.25, 64.25, 2, 71.5, "its edge rounds out, not in"},
        };
        for (const auto &c : kCases) CHECK(std::fabs(artColumnRightEdge(c.column, c.side, c.scale) - c.right) < 1e-9, c.what);

        // What the row skip in -drawSparseModelInRect: rests on: a cover in its column marks nothing past the width.
        for (const double scale : {1.0, 2.0, 3.0}) {
            for (double column = 40; column <= 320; column += 0.125) {
                const double side = column - 14;
                const double right = artColumnRightEdge(column, side, scale);
                CHECK(right <= column, "a draw of the column stops at or before the rows");
                CHECK(column - right < 1.0 / scale, "by less than a pixel");
                CHECK(wholePixels(right, scale), "on a whole pixel");
                // And it holds all a cover can land on: its corner and side, each moved to whole pixels.
                const double corner = artOnWholePixels(artColumnX(column, side), scale);
                CHECK(corner + artDrawnPixels(side, scale) / scale <= right + 1e-9, "with the cover inside it");
            }
        }
    }
    {
        g_context = "artColumnInView";
        const struct {
            double column;
            double scale;
            double x, y, width, height;
            ArtMarkRect expected;
            const char *what;
        } kCases[] = {
            {80, 2, 0, 1000, 800, 600, {0, 1000, 80, 600}, "the column, at any height"},
            {80, 2, 40, 1000, 800, 600, {40, 1000, 40, 600}, "scrolled partly out sideways: what's left of it"},
            {80, 2, 80, 1000, 800, 600, {}, "scrolled wholly out"},
            {80, 2, 500, 1000, 800, 600, {}, "far out"},
            {80, 2, 0, 1000, 50, 600, {0, 1000, 50, 600}, "a panel narrower than the column"},
            {0, 2, 0, 1000, 800, 600, {}, "no column"},
            {-1, 2, 0, 1000, 800, 600, {}, "a width below none"},
            {80, 2, 0, 0, 0, 0, {}, "nothing in view: a hidden view"},
            {80, 2, 0, 100.25, 800, 600, {0, 100, 80, 600.5}, "a scroll on no whole pixel: out on both sides"},
            {80.25, 2, 0, 1000, 800, 600, {0, 1000, 80, 600}, "a fractional width: in on the right"},
            {80, 1, 0.5, 100.5, 800, 600, {0, 100, 80, 601}, "at 1x"},
        };
        for (const auto &c : kCases) {
            CHECK(sameRect(artColumnInView(c.column, 64, c.scale, c.x, c.y, c.width, c.height), c.expected), c.what);
        }
        CHECK(sameRect(artColumnInView(40, 64, 2, 0, 1000, 800, 600), ArtMarkRect{0, 1000, 71, 600}), "a cover wider than its column");
    }
    {
        g_context = "artColumnOutsideView";
        const struct {
            double column;
            double scale;
            double height;
            double x, y, width, visibleHeight;
            std::vector<ArtMarkRect> expected;
            const char *what;
        } kCases[] = {
            {80, 2, 10000, 0, 0, 800, 600, {{0, 600, 80, 9400}}, "at the top: below"},
            {80, 2, 10000, 0, 1000, 800, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}}, "in the middle: above and below"},
            {80, 2, 10000, 0, 9400, 800, 600, {{0, 0, 80, 9400}}, "at the end: above"},
            {80, 2, 600, 0, 0, 800, 600, {}, "a list that just fits"},
            {80, 2, 400, 0, 0, 800, 600, {}, "a list shorter than the view"},
            {80, 2, 10000, 40, 1000, 800, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}, {0, 1000, 40, 600}}, "scrolled partly out sideways"},
            {80, 2, 10000, 500, 1000, 800, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}, {0, 1000, 80, 600}}, "scrolled wholly out"},
            {80, 2, 600, 500, 0, 800, 600, {{0, 0, 80, 600}}, "wholly out in a list that fits: only the side"},
            {80, 2, 10000, 0, 1000, 50, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}, {50, 1000, 30, 600}}, "a panel narrower than the column: the rest of it"},
            {80, 2, 10000, 20, 1000, 50, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}, {0, 1000, 20, 600}, {70, 1000, 10, 600}}, "and scrolled in it: both sides"},
            {0, 2, 10000, 0, 1000, 800, 600, {}, "width 0"},
            {-5, 2, 10000, 0, 1000, 800, 600, {}, "a width below none"},
            {80, 2, 0, 0, 0, 800, 600, {}, "no height"},
            {80, 2, 10000, 0, 0, 0, 0, {{0, 0, 80, 10000}}, "nothing in view: all of it, for when it's back"},
            {80, 2, 10000, 0, 100.25, 800, 600, {{0, 0, 80, 100}, {0, 700.5, 80, 9299.5}}, "a scroll on no whole pixel: away from the view"},
            {80, 1, 10000, 0, 100.5, 800, 600, {{0, 0, 80, 100}, {0, 701, 80, 9299}}, "at 1x"},
            {80, 0, 10000, 0, 100.5, 800, 600, {{0, 0, 80, 100}, {0, 701, 80, 9299}}, "no window counts as 1x"},
            {80.25, 2, 10000, 0, 1000, 800, 600, {{0, 0, 80, 1000}, {0, 1600, 80, 8400}}, "a fractional width stops before the rows"},
            {40, 2, 10000, 0, 1000, 800, 600, {{0, 0, 71, 1000}, {0, 1600, 71, 8400}}, "a cover wider than its column: as far as it can reach"},
        };
        for (const auto &c : kCases) {
            const ArtColumnOutside out = artColumnOutsideView(c.column, 64, c.scale, c.height, c.x, c.y, c.width, c.visibleHeight);
            CHECK_EQ(out.count, (int)c.expected.size(), c.what);
            for (int i = 0; i < out.count && i < (int)c.expected.size(); i++) CHECK(sameRect(out.rects[i], c.expected[i]), c.what);
        }

        // Whatever the view, a mark takes in no pixel that's in view, or a scroll would draw a sliver each tick, and
        // what's in view and what's marked leave none of the column out but a pixel a view's edge cuts.
        for (const double scale : {1.0, 2.0, 3.0}) {
            for (const double y : {0.0, 0.25, 0.5, 100.0, 100.25, 100.75, 9399.5, 9400.0}) {
                for (const double x : {0.0, 0.25, 30.0, 30.5, 80.0, 400.0}) {
                    const double height = 10000;
                    const double width = 300;
                    const double visibleHeight = 600;
                    const double column = 80;
                    const ArtColumnOutside out = artColumnOutsideView(column, 64, scale, height, x, y, width, visibleHeight);
                    double marked = 0;
                    for (int i = 0; i < out.count; i++) {
                        const ArtMarkRect &r = out.rects[i];
                        CHECK(r.width > 0 && r.height > 0, "nothing empty");
                        CHECK(r.x + r.width <= column, "nothing past the column");
                        CHECK(wholePixels(r.x, scale) && wholePixels(r.y, scale) && wholePixels(r.x + r.width, scale) && wholePixels(r.y + r.height, scale),
                              "on whole pixels");
                        const bool clearX = r.x + r.width <= x + 1e-9 || r.x >= x + width - 1e-9;
                        const bool clearY = r.y + r.height <= y + 1e-9 || r.y >= y + visibleHeight - 1e-9;
                        CHECK(clearX || clearY, "nothing in view");
                        marked += r.width * r.height;
                    }
                    const ArtMarkRect in = artColumnInView(column, 64, scale, x, y, width, visibleHeight);
                    CHECK(marked + in.width * in.height >= column * height - 2.0 * column / scale - 2.0 * visibleHeight / scale, "all of the column but a pixel's edge");
                }
            }
        }
    }
    {
        // Album colors: a cover's wash crosses the full width, so what's outside the view is all of the view's width, a
        // List wider than its panel included, left and right of the view in the rows it shows.
        g_context = "outsideViewUpTo, the full width";
        const struct {
            double right;
            double scale;
            double height;
            double x, y, width, visibleHeight;
            std::vector<ArtMarkRect> expected;
            const char *what;
        } kCases[] = {
            {400, 2, 10000, 0, 1000, 400, 600, {{0, 0, 400, 1000}, {0, 1600, 400, 8400}}, "as wide as the panel: above and below"},
            {400, 2, 10000, 0, 0, 400, 600, {{0, 600, 400, 9400}}, "at the top: below"},
            {600, 2, 10000, 200, 1000, 400, 600, {{0, 0, 600, 1000}, {0, 1600, 600, 8400}, {0, 1000, 200, 600}},
             "scrolled sideways to the end: the rows in view left of it"},
            {600, 2, 10000, 0, 1000, 400, 600, {{0, 0, 600, 1000}, {0, 1600, 600, 8400}, {400, 1000, 200, 600}},
             "wider than the panel at its left: right of it"},
            {600, 2, 600, 100, 0, 400, 600, {{0, 0, 100, 600}, {500, 0, 100, 600}}, "scrolled in a list that fits: both sides only"},
            {600, 2, 10000, 100.25, 1000, 400, 600, {{0, 0, 600, 1000}, {0, 1600, 600, 8400}, {0, 1000, 100, 600}, {500.5, 1000, 99.5, 600}},
             "on no whole pixel: away from the view"},
            {600, 1, 10000, 100.5, 1000, 400, 600, {{0, 0, 600, 1000}, {0, 1600, 600, 8400}, {0, 1000, 100, 600}, {501, 1000, 99, 600}},
             "at 1x"},
            {400.5, 1, 10000, 0, 1000, 400.5, 600, {{0, 0, 400.5, 1000}, {0, 1600, 400.5, 8400}}, "a fractional width: all of it, no sliver right"},
            {600, 2, 10000, 0, 0, 0, 0, {{0, 0, 600, 10000}}, "nothing in view: all of it, for when it's back"},
            {0, 2, 10000, 0, 1000, 400, 600, {}, "no width"},
            {600, 2, 0, 0, 0, 400, 600, {}, "no height"},
        };
        for (const auto &c : kCases) {
            const ArtColumnOutside out = outsideViewUpTo(c.right, c.scale, c.height, c.x, c.y, c.width, c.visibleHeight);
            CHECK_EQ(out.count, (int)c.expected.size(), c.what);
            for (int i = 0; i < out.count && i < (int)c.expected.size(); i++) CHECK(sameRect(out.rects[i], c.expected[i]), c.what);
        }

        // The column's marks are this with the column's right edge, so the factoring changed none of them.
        for (const double scale : {1.0, 2.0, 3.0}) {
            for (const double x : {0.0, 30.5, 400.0}) {
                for (const double column : {40.0, 80.25}) {
                    const ArtColumnOutside a = artColumnOutsideView(column, 64, scale, 10000, x, 100.25, 300, 600);
                    const ArtColumnOutside b = outsideViewUpTo(artColumnRightEdge(column, 64, scale), scale, 10000, x, 100.25, 300, 600);
                    CHECK_EQ(a.count, b.count, "the column's marks: the same count");
                    for (int i = 0; i < a.count && i < b.count; i++) CHECK(sameRect(a.rects[i], b.rects[i]), "and the same rects");
                }
            }
        }
    }
    TEST_MAIN_END();
}
