//
//  GridLayoutTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for GridLayout.h, the Grid style's geometry (p6-design Y8): the columns at their threshold widths and the
//  justified gaps; tile, cover and caption rects; y to tile row with the open block above, at and below a row; opening
//  and closing keeps the rows above; the height changes only with the column count; each hit kind, and estimated tiles
//  aren't hit; the anchor; yOfIndex closed and open; every focus move, into and out of the open block and at the edges;
//  the drops; the art window within 48 MB, and the open group in it for album colors; the detection window's points
//  per track and its cap; no groups; and at 7,189 groups, how many group starts each query reads, O(1) or O(log G).
//  The metrics come from DisplayStyle.h's constants, as the view's will. Compiled standalone (no SDK, no Foundation);
//  gating phase of Scripts/build.sh.
//

#include "simplaylist/GridLayout.h"
#include "simplaylist/ArtSize.h"
#include "simplaylist/DisplayStyle.h"
#include "TestHarness.h"

#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <memory>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

constexpr double kHeaderLine = 17;  // a header line at the normal display size
constexpr double kRow = 22;         // List's row at the normal display size

// What the view will pass: DisplayStyle.h's Grid constants for a tile size.
GridMetrics metricsFor(int64_t tileSize, double rowHeight = kRow) {
    GridMetrics m;
    m.coverSide = gridCoverSide(tileSize);
    m.captionHeight = gridCaptionHeight(kHeaderLine);
    m.coverCaptionGap = kGridCoverCaptionGap;
    m.minGap = kGridMinGap;
    m.margin = kGridMargin;
    m.rowHeight = rowHeight;
    m.openHeaderHeight = gridOpenHeaderHeight(rowHeight);
    m.openPad = kGridOpenPad;
    return m;
}

GridInputs inputsFor(int64_t itemCount, std::shared_ptr<const std::vector<int64_t>> starts, double width,
                     const GridMetrics &metrics, int64_t open = -1, int64_t detectedBegin = 0, int64_t detectedEnd = -1) {
    GridInputs in;
    in.itemCount = itemCount;
    in.detectedBegin = detectedBegin;
    in.detectedEnd = detectedEnd < 0 ? (starts ? (int64_t)starts->size() : 0) : detectedEnd;
    in.groupStarts = std::move(starts);
    in.contentWidth = width;
    in.metrics = metrics;
    in.openGroup = open;
    return in;
}

GridLayout grid(int64_t itemCount, std::vector<int64_t> starts, double width, const GridMetrics &metrics, int64_t open = -1,
                int64_t detectedBegin = 0, int64_t detectedEnd = -1) {
    return GridLayout(inputsFor(itemCount, std::make_shared<const std::vector<int64_t>>(std::move(starts)), width, metrics,
                                open, detectedBegin, detectedEnd));
}

// Ten groups of 60 tracks. At 720 points and medium tiles: 4 columns at the minimum gap, rows [0..3], [4..7], [8, 9].
// Group 6 is 30..40, 11 tracks, in row 1, column 2.
const std::vector<int64_t> kStarts = {0, 5, 12, 13, 20, 28, 30, 41, 47, 50};
constexpr int64_t kItems = 60;
constexpr double kWidth = 720;
// Medium: a tile row is 16 + 160 + 6 + 38 = 220. Group 6's block: 32 + 11 x 22 + 12 = 286.
constexpr double kTileRow = 220;
constexpr double kBlock6 = 32 + 11 * 22 + 12;

void checkRectAt(const GridRect &got, double x, double y, double w, double h, const char *what, const char *file,
                 int line) {
    g_checks++;
    if (std::fabs(got.x - x) > 0.001 || std::fabs(got.y - y) > 0.001 || std::fabs(got.width - w) > 0.001 ||
        std::fabs(got.height - h) > 0.001) {
        FAIL_AT(file, line, "%s: got {%g, %g, %g, %g}, expected {%g, %g, %g, %g}", what, got.x, got.y, got.width,
                got.height, x, y, w, h);
    }
}
#define CHECK_RECT(got, x, y, w, h, what) checkRectAt(got, x, y, w, h, what, __FILE__, __LINE__)

void checkHitAt(const GridHit &got, GridHit::Kind kind, int64_t group, int64_t index, const char *what, const char *file,
                int line) {
    g_checks++;
    if (got.kind != kind || got.group != group || got.index != index) {
        FAIL_AT(file, line, "%s: got kind %d group %lld index %lld, expected kind %d group %lld index %lld", what, got.kind,
                got.group, got.index, kind, group, index);
    }
}
#define CHECK_HIT(got, kind, group, index, what) checkHitAt(got, kind, group, index, what, __FILE__, __LINE__)

void checkFocusAt(const GridFocus &got, int64_t index, bool onTile, int64_t open, bool moved, const char *what,
                  const char *file, int line) {
    g_checks++;
    if (got.index != index || got.onTile != onTile || got.openGroup != open || got.moved != moved) {
        FAIL_AT(file, line,
                "%s: got index %lld onTile %d open %lld moved %d, expected index %lld onTile %d open %lld moved %d", what,
                got.index, got.onTile, got.openGroup, got.moved, index, onTile, open, moved);
    }
}
#define CHECK_FOCUS(got, index, onTile, open, moved, what) \
    checkFocusAt(got, index, onTile, open, moved, what, __FILE__, __LINE__)

void checkDropAt(const GridDrop &got, int64_t row, int64_t index, bool vertical, const char *what, const char *file,
                 int line) {
    g_checks++;
    if (got.row != row || got.index != index || got.vertical != vertical) {
        FAIL_AT(file, line, "%s: got row %lld index %lld vertical %d, expected row %lld index %lld vertical %d", what,
                got.row, got.index, got.vertical, row, index, vertical);
    }
}
#define CHECK_DROP(got, row, index, vertical, what) checkDropAt(got, row, index, vertical, what, __FILE__, __LINE__)

// The anchor by its definition, from yOfIndex alone: the least item top at or below the top, and of the tracks there
// the first; with none, the last track.
GridAnchor bruteAnchor(const GridLayout &layout, double top) {
    int64_t best = -1;
    double bestY = 0;
    for (int64_t i = 0; i < layout.itemCount(); i++) {
        const double y = layout.yOfIndex(i);
        if (y >= top && (best < 0 || y < bestY)) {
            best = i;
            bestY = y;
        }
    }
    if (best < 0) best = layout.itemCount() - 1;
    return GridAnchor{best, top - layout.yOfIndex(best)};
}

int64_t ceilLog2(int64_t n) {
    int64_t bits = 0;
    while (((int64_t)1 << bits) < n) bits++;
    return bits;
}

}  // namespace

int main() {
    // --- The metrics, from DisplayStyle.h ---
    {
        g_context = "metrics";
        CHECK_DOUBLE_EQ(metricsFor(0).coverSide, 120, "small cover");
        CHECK_DOUBLE_EQ(metricsFor(1).coverSide, 160, "medium cover");
        CHECK_DOUBLE_EQ(metricsFor(2).coverSide, 200, "large cover");
        const GridLayout medium = grid(kItems, kStarts, kWidth, metricsFor(1));
        CHECK_DOUBLE_EQ(medium.tileRowHeight(), kTileRow, "a tile row: gap, cover, gap to the caption, caption");
        CHECK_DOUBLE_EQ(grid(kItems, kStarts, kWidth, metricsFor(0)).tileRowHeight(), 180, "small");
        CHECK_DOUBLE_EQ(grid(kItems, kStarts, kWidth, metricsFor(2)).tileRowHeight(), 260, "large");
    }

    // --- Columns at the threshold widths, none between them; justified gaps ---
    for (int64_t size = 0; size <= 2; size++) {
        g_context = "columns, tile size " + std::to_string(size);
        const GridMetrics m = metricsFor(size);
        for (int64_t k = 1; k <= 12; k++) {
            const double threshold = 2 * m.margin + k * m.coverSide + (k - 1) * m.minGap;
            const double next = threshold + m.coverSide + m.minGap;
            const GridLayout at = grid(kItems, kStarts, threshold, m);
            CHECK_EQ(at.columns(), k, "k columns from their threshold width");
            if (k > 1) {
                CHECK_DOUBLE_EQ(at.gapX(), m.minGap, "the minimum gap at the threshold");
                CHECK_EQ(grid(kItems, kStarts, threshold - 0.25, m).columns(), k - 1, "one fewer just under it");
            }
            bool same = true;
            bool justified = true;
            for (double w = threshold; w < next; w += 0.25) {
                const GridLayout layout = grid(kItems, kStarts, w, m);
                if (layout.columns() != k) same = false;
                if (k < 2) continue;
                // The spare width in the gaps: the first tile at the margin, the last ending at the margin, equal gaps.
                if (std::fabs(layout.tileX(0) - m.margin) > 1e-9) justified = false;
                if (std::fabs(layout.tileX(k - 1) + m.coverSide - (w - m.margin)) > 1e-9) justified = false;
                if (layout.gapX() < m.minGap - 1e-9) justified = false;
                for (int64_t c = 0; c + 1 < k; c++) {
                    if (std::fabs(layout.tileX(c + 1) - layout.tileX(c) - m.coverSide - layout.gapX()) > 1e-9) {
                        justified = false;
                    }
                }
            }
            CHECK(same, "the same column count up to the next threshold");
            CHECK(justified, "justified gaps between the thresholds");
        }
        // Under one tile's width: one column, at the margin, no gap.
        const GridLayout narrow = grid(kItems, kStarts, 100, m);
        CHECK_EQ(narrow.columns(), 1, "one column however narrow");
        CHECK_DOUBLE_EQ(narrow.gapX(), 0, "no gap with one column");
        CHECK_DOUBLE_EQ(narrow.tileX(0), m.margin, "at the margin");
        const GridLayout single = grid(kItems, kStarts, 2 * m.margin + 2 * m.coverSide, m);
        CHECK_EQ(single.columns(), 1, "one column short of two tiles and a gap");
        CHECK_DOUBLE_EQ(single.tileX(0), m.margin, "one column starts at the margin, the spare on its right");
    }

    // --- Tile, cover and caption rects ---
    {
        g_context = "rects";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1));
        CHECK_EQ(layout.columns(), 4, "4 columns");
        CHECK_EQ(layout.tileRows(), 3, "3 rows");
        CHECK_RECT(layout.tileRect(0), 16, 16, 160, 204, "group 0: under the gap, cover and caption");
        CHECK_RECT(layout.tileRect(5), 192, 236, 160, 204, "group 5, row 1 column 1");
        CHECK_RECT(layout.coverRect(5), 192, 236, 160, 160, "its cover");
        CHECK_RECT(layout.captionRect(5), 192, 402, 160, 38, "its caption, 6 under the cover");
        CHECK_RECT(layout.tileRect(9), 192, 456, 160, 204, "the last, row 2 column 1");
        CHECK_RECT(layout.tileRect(10), 0, 0, 0, 0, "past the last group: empty");
        CHECK_RECT(layout.coverRect(-1), 0, 0, 0, 0, "no group: empty");
        CHECK_RECT(layout.captionRect(10), 0, 0, 0, 0, "no group: empty caption");
        CHECK_DOUBLE_EQ(layout.totalHeight(), 3 * kTileRow + 16, "three rows and the bottom gap");

        // Justified at 800: 4 columns, (768 - 640) / 3 between them.
        const GridLayout wide = grid(kItems, kStarts, 800, metricsFor(1));
        CHECK_FLOAT_EQ(wide.gapX(), 128.0 / 3, "the spare width in the gaps");
        CHECK_RECT(wide.coverRect(3), 800 - 16 - 160, 16, 160, 160, "the last column ends at the margin");
        CHECK_RECT(wide.coverRect(1), 16 + 160 + 128.0 / 3, 16, 160, 160, "column 1");

        // Under the open group's row the rects move down by its block.
        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        CHECK_RECT(open.tileRect(5), 192, 236, 160, 204, "in the open row: unmoved");
        CHECK_RECT(open.tileRect(9), 192, 456 + kBlock6, 160, 204, "under the block: down by it");
    }

    // --- y to tile row, with the open block above, at and below a row ---
    {
        g_context = "rows and the open block";
        const GridLayout closed = grid(kItems, kStarts, kWidth, metricsFor(1));
        for (int64_t r = 0; r < 3; r++) {
            CHECK_DOUBLE_EQ(closed.rowTop(r), r * kTileRow, "closed: rows at whole tile rows");
            CHECK_EQ(closed.tileRowAt(r * kTileRow), r, "a row's top is in it");
            CHECK_EQ(closed.tileRowAt(r * kTileRow + kTileRow - 0.5), r, "its bottom too");
        }
        CHECK_EQ(closed.tileRowAt(-0.5), -1, "above the first");
        CHECK_EQ(closed.tileRowAt(3 * kTileRow), -1, "the bottom gap");
        CHECK_EQ(closed.tileRowAt(5000), -1, "past the end");

        // Group 6 open, in row 1: row 0 above the block, row 1 at it, row 2 under it.
        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        CHECK_EQ(open.openGroup(), 6, "open");
        CHECK_EQ(open.openRow(), 1, "in row 1");
        CHECK_DOUBLE_EQ(open.openBlockTop(), 440, "the block under its row");
        CHECK_DOUBLE_EQ(open.openBlockHeight(), kBlock6, "header, 11 tracks, pad");
        CHECK_DOUBLE_EQ(open.openTracksTop(), 472, "the tracks under the header");
        CHECK_DOUBLE_EQ(open.rowTop(0), 0, "row 0 above");
        CHECK_DOUBLE_EQ(open.rowTop(1), 220, "row 1 at it");
        CHECK_DOUBLE_EQ(open.rowTop(2), 440 + kBlock6, "row 2 under it");
        CHECK_EQ(open.tileRowAt(100), 0, "y in row 0");
        CHECK_EQ(open.tileRowAt(439.5), 1, "y at the bottom of the open row");
        CHECK_EQ(open.tileRowAt(440), -1, "y at the block's top");
        CHECK_EQ(open.tileRowAt(440 + kBlock6 - 0.5), -1, "y at the block's bottom");
        CHECK_EQ(open.tileRowAt(440 + kBlock6), 2, "y at the row under it");
        CHECK_DOUBLE_EQ(open.totalHeight(), 3 * kTileRow + kBlock6 + 16, "the block in the height");

        // The block above every other row: group 1 open, row 0.
        const GridLayout first = grid(kItems, kStarts, kWidth, metricsFor(1), 1);
        const double block1 = 32 + 7 * kRow + 12;
        CHECK_DOUBLE_EQ(first.openBlockTop(), 220, "under row 0");
        CHECK_DOUBLE_EQ(first.rowTop(1), 220 + block1, "row 1 under the block");
        CHECK_DOUBLE_EQ(first.rowTop(2), 440 + block1, "row 2 under the block");
        CHECK_EQ(first.tileRowAt(220 + block1 + 10), 1, "y under the block, row 1");

        // The block under the last row: group 8 open, row 2.
        const GridLayout last = grid(kItems, kStarts, kWidth, metricsFor(1), 8);
        CHECK_DOUBLE_EQ(last.openBlockTop(), 660, "under the last row");
        CHECK_DOUBLE_EQ(last.totalHeight(), 660 + 32 + 3 * kRow + 12 + 16, "then the bottom gap");
        CHECK_EQ(last.tileRowAt(659.5), 2, "the last row");
        CHECK_EQ(last.tileRowAt(670), -1, "the block");

        // Only a detected group opens.
        CHECK_EQ(grid(kItems, kStarts, kWidth, metricsFor(1), 1, 2, 8).openGroup(), -1, "an estimated group: none");
        CHECK_EQ(grid(kItems, kStarts, kWidth, metricsFor(1), 10).openGroup(), -1, "no such group: none");
        CHECK_EQ(grid(kItems, kStarts, kWidth, metricsFor(1), -3).openGroup(), -1, "negative: none");
    }

    // --- Opening and closing keeps the rows above ---
    {
        g_context = "open keeps the rows above";
        std::vector<int64_t> starts;
        for (int64_t g = 0; g < 50; g++) starts.push_back(g * 3 + (g % 4));
        const int64_t items = starts.back() + 9;
        const GridLayout closed = grid(items, starts, 900, metricsFor(1));
        bool above = true;
        bool below = true;
        bool tiles = true;
        for (int64_t o = 0; o < 50; o++) {
            const GridLayout open = grid(items, starts, 900, metricsFor(1), o);
            for (int64_t r = 0; r < closed.tileRows(); r++) {
                if (r <= open.openRow() && open.rowTop(r) != closed.rowTop(r)) above = false;
                if (r > open.openRow() && open.rowTop(r) != closed.rowTop(r) + open.openBlockHeight()) below = false;
            }
            for (int64_t g = 0; g < 50; g++) {
                const GridRect a = open.tileRect(g);
                const GridRect b = closed.tileRect(g);
                const double shift = g / closed.columns() > open.openRow() ? open.openBlockHeight() : 0;
                if (a.x != b.x || a.y != b.y + shift) tiles = false;
            }
            if (open.totalHeight() != closed.totalHeight() + open.openBlockHeight()) below = false;
        }
        CHECK(above, "rows down to the open one stay where they were");
        CHECK(below, "rows under it move down by its block, and so does the end");
        CHECK(tiles, "every tile with its row");
    }

    // --- The height changes only with the column count ---
    {
        g_context = "height and columns";
        std::vector<int64_t> starts;
        for (int64_t g = 0; g < 37; g++) starts.push_back(g * 4);
        for (int64_t open : std::initializer_list<int64_t>{-1, 5}) {
            bool onlyWithColumns = true;
            int64_t changes = 0;
            const GridLayout first = grid(150, starts, 150, metricsFor(1), open);
            int64_t columns = first.columns();
            double height = first.totalHeight();
            for (double w = 150; w <= 2400; w += 0.5) {
                const GridLayout layout = grid(150, starts, w, metricsFor(1), open);
                if (layout.totalHeight() != height) {
                    changes++;
                    if (layout.columns() == columns) onlyWithColumns = false;
                }
                columns = layout.columns();
                height = layout.totalHeight();
            }
            CHECK(onlyWithColumns, "no height change without a column change");
            CHECK(changes > 5, "and it does change with them");
        }
    }

    // --- Each hit kind; estimated tiles aren't hit ---
    {
        g_context = "hit test";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        // Row 1 is 220..440, its covers 236..396, captions 402..440. Column 1 is 192..352.
        CHECK_HIT(layout.hitTest(250, 300), GridHit::Tile, 5, 28, "a cover");
        CHECK_HIT(layout.hitTest(192, 236), GridHit::Tile, 5, 28, "a cover's top left corner");
        CHECK_HIT(layout.hitTest(250, 420), GridHit::Tile, 5, 28, "a caption");
        CHECK_HIT(layout.hitTest(250, 439.5), GridHit::Tile, 5, 28, "a caption's bottom");
        CHECK_HIT(layout.hitTest(400, 300), GridHit::Tile, 6, 30, "the open group's tile");
        CHECK_HIT(layout.hitTest(250, 228), GridHit::None, -1, -1, "the gap above a cover");
        CHECK_HIT(layout.hitTest(250, 399), GridHit::None, -1, -1, "between a cover and its caption");
        CHECK_HIT(layout.hitTest(184, 300), GridHit::None, -1, -1, "between two tiles");
        CHECK_HIT(layout.hitTest(352, 300), GridHit::None, -1, -1, "a cover's right edge");
        CHECK_HIT(layout.hitTest(8, 300), GridHit::None, -1, -1, "the left margin");
        CHECK_HIT(layout.hitTest(712, 300), GridHit::None, -1, -1, "the right margin");
        CHECK_HIT(layout.hitTest(450, 726 + 100), GridHit::None, -1, -1, "where a short last row has no tile");
        CHECK_HIT(layout.hitTest(250, 726 + 100), GridHit::Tile, 9, 50, "the last tile, under the block");
        // The block: header 440..472, tracks 472..714, pad 714..726.
        CHECK_HIT(layout.hitTest(600, 450), GridHit::OpenHeader, 6, 30, "the open header, across the width");
        CHECK_HIT(layout.hitTest(5, 472), GridHit::Track, 6, 30, "the first track");
        CHECK_HIT(layout.hitTest(700, 472 + 3 * kRow + 5), GridHit::Track, 6, 33, "a track, across the width");
        CHECK_HIT(layout.hitTest(300, 713.5), GridHit::Track, 6, 40, "the last track");
        CHECK_HIT(layout.hitTest(300, 720), GridHit::None, -1, -1, "the block's pad");
        CHECK_HIT(layout.hitTest(250, layout.totalHeight() - 8), GridHit::None, -1, -1, "the bottom gap");
        CHECK_HIT(layout.hitTest(250, -1), GridHit::None, -1, -1, "above");
        CHECK_HIT(layout.hitTest(250, layout.totalHeight()), GridHit::None, -1, -1, "past the end");

        // Detected [2, 8): estimated tiles aren't hit.
        const GridLayout estimated = grid(kItems, kStarts, kWidth, metricsFor(1), -1, 2, 8);
        CHECK(!estimated.isDetected(0) && !estimated.isDetected(9) && estimated.isDetected(2), "detected [2, 8)");
        CHECK(estimated.detectedBegin() == 2 && estimated.detectedEnd() == 8, "its ends as taken");
        const GridLayout clamped = grid(kItems, kStarts, kWidth, metricsFor(1), -1, -3, 40);
        CHECK(clamped.detectedBegin() == 0 && clamped.detectedEnd() == 10, "within the groups");
        CHECK_HIT(estimated.hitTest(50, 100), GridHit::None, -1, -1, "an estimated cover");
        CHECK_HIT(estimated.hitTest(250, 200), GridHit::None, -1, -1, "an estimated caption");
        CHECK_HIT(estimated.hitTest(250, 456 + 50), GridHit::None, -1, -1, "an estimated tile after them");
        CHECK_HIT(estimated.hitTest(400, 100), GridHit::Tile, 2, 12, "a detected one");
        CHECK_HIT(estimated.hitTest(600, 300), GridHit::Tile, 7, 41, "the last detected");
    }

    // --- groupsBetween ---
    {
        g_context = "groups between";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        GridGroupRange r = layout.groupsBetween(0, 100);
        CHECK(r.begin == 0 && r.end == 4, "row 0");
        r = layout.groupsBetween(100, 300);
        CHECK(r.begin == 0 && r.end == 8, "rows 0 and 1");
        r = layout.groupsBetween(450, 700);
        CHECK(r.empty() && r.begin == 8, "only the block: none, where row 2 begins");
        r = layout.groupsBetween(450, 800);
        CHECK(r.begin == 8 && r.end == 10, "the block and row 2");
        r = layout.groupsBetween(220, 440);
        CHECK(r.begin == 4 && r.end == 8, "exactly row 1");
        r = layout.groupsBetween(-500, 5000);
        CHECK(r.begin == 0 && r.end == 10, "everything");
        r = layout.groupsBetween(5000, 6000);
        CHECK(r.empty(), "past the end");
        r = layout.groupsBetween(300, 300);
        CHECK(r.empty(), "no height");
    }

    // --- anchorAt: offset at most 0, a top inside the open block, the end ---
    {
        g_context = "anchor";
        const GridLayout closed = grid(kItems, kStarts, kWidth, metricsFor(1));
        GridAnchor a = closed.anchorAt(0);
        CHECK(a.index == 0 && a.offset == 0, "the top");
        a = closed.anchorAt(-10);
        CHECK(a.index == 0 && a.offset == -10, "above the top");
        a = closed.anchorAt(100);
        CHECK(a.index == 20 && a.offset == -120, "inside row 0: row 1's first tile");
        a = closed.anchorAt(220);
        CHECK(a.index == 20 && a.offset == 0, "at row 1's top");
        a = closed.anchorAt(670);
        CHECK(a.index == 59 && a.offset == 670 - 440, "the bottom gap: the last track, above 0");

        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        a = open.anchorAt(300);
        CHECK(a.index == 30 && a.offset == 300 - 472, "inside the open row: the block's first track");
        a = open.anchorAt(440);
        CHECK(a.index == 30 && a.offset == -32, "at the block's top: its first track under the header");
        a = open.anchorAt(472);
        CHECK(a.index == 30 && a.offset == 0, "at the first track");
        a = open.anchorAt(480);
        CHECK(a.index == 31 && a.offset == 480 - 494, "inside the first track: the second");
        a = open.anchorAt(710);
        CHECK(a.index == 47 && a.offset == 710 - 726, "inside the last track: the row under the block");
        a = open.anchorAt(720);
        CHECK(a.index == 47 && a.offset == -6, "the pad: the row under the block");
        a = open.anchorAt(open.totalHeight() - 4);
        CHECK(a.index == 59 && a.offset > 0, "the end: the last track, above 0");

        // The leftmost tile open: its row's next tile. The open tile alone in its row: the block's first track.
        a = grid(kItems, kStarts, kWidth, metricsFor(1), 4).anchorAt(220);
        CHECK(a.index == 28 && a.offset == 0, "the leftmost tile open: the next in the row");
        const GridLayout single = grid(kItems, kStarts, 192, metricsFor(1), 3);
        CHECK_EQ(single.columns(), 1, "one column");
        a = single.anchorAt(single.rowTop(3));
        CHECK(a.index == 13 && a.offset == -(kTileRow + 32), "the open tile alone: its first track");
        // The last group open: its last track is the last item.
        const GridLayout lastOpen = grid(kItems, kStarts, kWidth, metricsFor(1), 9);
        a = lastOpen.anchorAt(lastOpen.totalHeight() - 1);
        CHECK(a.index == 59 && a.offset == lastOpen.totalHeight() - 1 - lastOpen.yOfIndex(59), "its last track");

        // Every top, against the definition: the least item top at or below the top, the first track there; an exact
        // restore; never above 0 but at the end.
        bool definition = true;
        bool restore = true;
        bool notAbove = true;
        for (int64_t o : std::initializer_list<int64_t>{-1, 0, 3, 4, 6, 9}) {
            for (double width : {192.0, 368.0, 720.0, 1000.0}) {
                const GridLayout layout = grid(kItems, kStarts, width, metricsFor(1), o);
                for (double top = -40; top < layout.totalHeight() + 40; top += 2.5) {
                    const GridAnchor got = layout.anchorAt(top);
                    const GridAnchor want = bruteAnchor(layout, top);
                    if (got.index != want.index || got.offset != want.offset) definition = false;
                    if (layout.yOfIndex(got.index) + got.offset != top) restore = false;
                    if (got.offset > 0 && layout.yOfIndex(kItems - 1) >= top) notAbove = false;
                }
            }
        }
        CHECK(definition, "every top: the first item at or below it");
        CHECK(restore, "every top: yOfIndex + offset is the top");
        CHECK(notAbove, "every top: an offset above 0 only with nothing below");
    }

    // --- yOfIndex and itemRectOfIndex, closed and open ---
    {
        g_context = "yOfIndex";
        const GridLayout closed = grid(kItems, kStarts, kWidth, metricsFor(1));
        CHECK_DOUBLE_EQ(closed.yOfIndex(0), 0, "the first");
        CHECK_DOUBLE_EQ(closed.yOfIndex(31), 220, "closed: its tile row");
        CHECK_DOUBLE_EQ(closed.yOfIndex(47), 440, "row 2");
        CHECK_DOUBLE_EQ(closed.yOfIndex(-1), 0, "before the first");
        CHECK_DOUBLE_EQ(closed.yOfIndex(kItems), closed.totalHeight(), "past the last: the end");
        CHECK_RECT(closed.itemRectOfIndex(31), 368, 220, 160, 220, "closed: the tile's column of its row");
        CHECK_RECT(closed.itemRectOfIndex(60), 0, closed.totalHeight(), 0, 0, "no track: empty");

        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        CHECK_DOUBLE_EQ(open.yOfIndex(30), 472, "open: the first track's row");
        CHECK_DOUBLE_EQ(open.yOfIndex(31), 494, "open: its own row");
        CHECK_DOUBLE_EQ(open.yOfIndex(40), 472 + 10 * kRow, "open: the last track");
        CHECK_DOUBLE_EQ(open.yOfIndex(28), 220, "a closed group in the open row");
        CHECK_DOUBLE_EQ(open.yOfIndex(47), 726, "under the block");
        CHECK_RECT(open.itemRectOfIndex(31), 0, 494, kWidth, kRow, "open: its row across the width");
        CHECK_RECT(open.itemRectOfIndex(47), 16, 726, 160, 220, "under the block: the tile's column");

        CHECK_EQ(open.groupOf(0), 0, "group of the first");
        CHECK_EQ(open.groupOf(12), 2, "a group's start");
        CHECK_EQ(open.groupOf(19), 3, "a group's end");
        CHECK_EQ(open.groupOf(59), 9, "the last");
        CHECK_EQ(open.groupOf(60), -1, "no track");
        CHECK_EQ(open.groupStart(7), 41, "a start");
        CHECK_EQ(open.groupEnd(9), 60, "the last group's end");
    }

    // --- moveFocus ---
    {
        g_context = "focus, closed";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1));
        // Rows [0..3], [4..7], [8, 9]. A tile is named by its group's first track.
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Left), 20, true, -1, true, "left");
        CHECK_FOCUS(layout.moveFocus(0, true, GridMove::Left), 0, true, -1, false, "left at the first");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Right), 30, true, -1, true, "right");
        CHECK_FOCUS(layout.moveFocus(13, true, GridMove::Right), 20, true, -1, true, "right across rows");
        CHECK_FOCUS(layout.moveFocus(50, true, GridMove::Right), 50, true, -1, false, "right at the last");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Up), 5, true, -1, true, "up a column");
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::Up), 5, true, -1, false, "up at the first row");
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::Down), 28, true, -1, true, "down a column");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Down), 50, true, -1, true, "down into the short row");
        CHECK_FOCUS(layout.moveFocus(30, true, GridMove::Down), 50, true, -1, true, "past the short row: its last");
        CHECK_FOCUS(layout.moveFocus(50, true, GridMove::Down), 50, true, -1, false, "down at the last row");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Home), 0, true, -1, true, "home");
        CHECK_FOCUS(layout.moveFocus(0, true, GridMove::Home), 0, true, -1, false, "home at the first");
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::End), 50, true, -1, true, "end");
        CHECK_FOCUS(layout.moveFocus(50, true, GridMove::End), 50, true, -1, false, "end at the last");
        CHECK_FOCUS(layout.moveFocus(31, true, GridMove::Left), 28, true, -1, true, "a tile, by any of its tracks");
        CHECK_FOCUS(layout.moveFocus(31, false, GridMove::Left), 28, true, -1, true, "a closed group's track: tile");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Open), 28, false, 5, true, "open: the first track");
        CHECK_FOCUS(layout.moveFocus(28, true, GridMove::Close), 28, true, -1, false, "close with none open");
        // Page: the item a page away in the column; at least a step.
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::PageDown, 440), 50, true, -1, true, "page down two rows");
        CHECK_FOCUS(layout.moveFocus(12, true, GridMove::PageDown, 440), 50, true, -1, true, "page down, short row");
        CHECK_FOCUS(layout.moveFocus(50, true, GridMove::PageUp, 440), 5, true, -1, true, "page up two rows");
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::PageDown, 100), 28, true, -1, true, "a short page: a step");
        CHECK_FOCUS(layout.moveFocus(50, true, GridMove::PageDown, 440), 50, true, -1, false, "page down at the end");
        CHECK_FOCUS(layout.moveFocus(5, true, GridMove::PageUp, 440), 5, true, -1, false, "page up at the top");
        // No focus: from the first tile, as List's from its first row.
        CHECK_FOCUS(layout.moveFocus(-1, false, GridMove::Down), 20, true, -1, true, "no focus, down");
        CHECK_FOCUS(layout.moveFocus(-1, false, GridMove::Up), 0, true, -1, true, "no focus, up: the first");
        CHECK_FOCUS(layout.moveFocus(-1, false, GridMove::End), 50, true, -1, true, "no focus, end");
        CHECK_FOCUS(layout.moveFocus(kItems, false, GridMove::Left), 0, true, -1, true, "past the end: no focus");

        g_context = "focus, group 6 open";
        // Group 6 is 30..40 in row 1, column 2; its block is between rows 1 and 2.
        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        CHECK_FOCUS(open.moveFocus(20, true, GridMove::Down), 30, false, 6, true, "down from the open row: the block");
        CHECK_FOCUS(open.moveFocus(30, true, GridMove::Down), 30, false, 6, true, "down from the open tile too");
        CHECK_FOCUS(open.moveFocus(12, true, GridMove::Down), 30, true, 6, true, "down onto the open tile");
        CHECK_FOCUS(open.moveFocus(47, true, GridMove::Up), 40, false, 6, true, "up from under it: the last track");
        CHECK_FOCUS(open.moveFocus(31, false, GridMove::Up), 30, false, 6, true, "up a track");
        CHECK_FOCUS(open.moveFocus(30, false, GridMove::Up), 30, true, 6, true, "up out of the top: its tile");
        CHECK_FOCUS(open.moveFocus(39, false, GridMove::Down), 40, false, 6, true, "down a track");
        CHECK_FOCUS(open.moveFocus(40, false, GridMove::Down), 50, true, 6, true,
                    "down out of the bottom: the next row in its column, or its last");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::Left), 28, true, 6, true, "left from a track: the one before");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::Right), 41, true, 6, true, "right: the group after");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::Home), 0, true, 6, true, "home");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::End), 50, true, 6, true, "end: the last tile");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::Open), 33, false, 6, false, "open, already open");
        CHECK_FOCUS(open.moveFocus(30, true, GridMove::Open), 30, false, 6, true, "open on its tile: its first track");
        CHECK_FOCUS(open.moveFocus(33, false, GridMove::Close), 30, true, -1, true, "close from a track: its tile");
        CHECK_FOCUS(open.moveFocus(12, true, GridMove::Close), 12, true, -1, true, "close from another tile: stays");
        CHECK_FOCUS(open.moveFocus(47, true, GridMove::Open), 47, false, 8, true, "open another: one open at a time");
        CHECK_FOCUS(open.moveFocus(33, true, GridMove::Left), 28, true, 6, true, "onTile: the tile, open or not");
        // Page through the block: 110 points is 5 tracks.
        CHECK_FOCUS(open.moveFocus(31, false, GridMove::PageDown, 110), 36, false, 6, true, "page down in the block");
        CHECK_FOCUS(open.moveFocus(31, false, GridMove::PageUp, 110), 30, true, 6, true, "page up out of it: the tile");
        CHECK_FOCUS(open.moveFocus(30, true, GridMove::PageDown, 440), 38, false, 6, true, "page down into it");
        CHECK_FOCUS(open.moveFocus(40, false, GridMove::PageDown, 5), 50, true, 6, true, "a short page: a step");
        CHECK_FOCUS(open.moveFocus(30, false, GridMove::PageDown, 220), 40, false, 6, true, "to the pad: its last");

        g_context = "focus, the last group open";
        const GridLayout last = grid(kItems, kStarts, kWidth, metricsFor(1), 9);
        CHECK_FOCUS(last.moveFocus(0, true, GridMove::End), 59, false, 9, true, "end: the last track");
        CHECK_FOCUS(last.moveFocus(59, false, GridMove::End), 59, false, 9, false, "end there");
        CHECK_FOCUS(last.moveFocus(47, true, GridMove::Down), 50, false, 9, true, "down from its row");
        CHECK_FOCUS(last.moveFocus(59, false, GridMove::Down), 59, false, 9, false, "down at the last track");
        CHECK_FOCUS(last.moveFocus(59, false, GridMove::Right), 59, false, 9, false, "right at the last group");
        CHECK_FOCUS(last.moveFocus(47, true, GridMove::PageDown, 2000), 59, false, 9, true, "page past the end");

        g_context = "focus, estimated";
        const GridLayout estimated = grid(kItems, kStarts, kWidth, metricsFor(1), -1, 2, 8);
        CHECK_FOCUS(estimated.moveFocus(0, true, GridMove::Open), 0, true, -1, false, "an estimated tile doesn't open");
        CHECK_FOCUS(estimated.moveFocus(41, true, GridMove::Right), 47, true, -1, true, "keys reach an estimated tile");
    }

    // --- dropTarget: gaps, the open list, past the end ---
    {
        g_context = "drops";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1));
        // Tile centres at 96 + 176 c. Row 0 is 0..220.
        GridDrop d = layout.dropTarget(50, 100);
        CHECK_DROP(d, 0, 0, true, "left of the first centre: before group 0");
        CHECK_RECT(d.caret, 8, 16, 0, 204, "in the left margin, the tile's height");
        d = layout.dropTarget(100, 100);
        CHECK_DROP(d, 5, 5, true, "right of a centre: before the next group");
        CHECK_RECT(d.caret, 184, 16, 0, 204, "in the gap's middle");
        d = layout.dropTarget(184, 10);
        CHECK_DROP(d, 5, 5, true, "in a gap, the row's top gap too: before the next group");
        d = layout.dropTarget(700, 100);
        CHECK_DROP(d, 20, 20, true, "past the row's last tile: before the next row's first");
        CHECK_RECT(d.caret, 712, 16, 0, 204, "in the right margin");
        d = layout.dropTarget(600, 500);
        CHECK_DROP(d, kItems, -1, true, "past the last tile in its row: the end");
        CHECK_RECT(d.caret, 360, 456, 0, 204, "after the last tile");
        d = layout.dropTarget(300, 670);
        CHECK_DROP(d, kItems, -1, true, "past the last tile row: the end");
        CHECK_RECT(d.caret, 360, 456, 0, 204, "after the last tile");
        d = layout.dropTarget(300, 5000);
        CHECK_DROP(d, kItems, -1, true, "far past: the end");
        d = layout.dropTarget(300, -20);
        CHECK_DROP(d, 12, 12, true, "above the top: the first row");

        const GridLayout open = grid(kItems, kStarts, kWidth, metricsFor(1), 6);
        // Header 440..472, tracks 472..714, pad 714..726.
        d = open.dropTarget(300, 450);
        CHECK_DROP(d, 30, 30, false, "the open header: before its first track");
        CHECK_RECT(d.caret, 0, 472, kWidth, 0, "a bar across");
        d = open.dropTarget(300, 472 + 3 * kRow + 5);
        CHECK_DROP(d, 33, 33, false, "in a track's top half: before it");
        CHECK_RECT(d.caret, 0, 472 + 3 * kRow, kWidth, 0, "at its top");
        d = open.dropTarget(300, 472 + 3 * kRow + 15);
        CHECK_DROP(d, 34, 34, false, "in its bottom half: after it");
        d = open.dropTarget(300, 720);
        CHECK_DROP(d, 41, 41, false, "the pad: after the last track");
        CHECK_RECT(d.caret, 0, 714, kWidth, 0, "under it");
        d = open.dropTarget(300, 300);
        CHECK_DROP(d, 30, 30, true, "the open row's tiles as any row: past column 1's centre, before group 6");
        CHECK_RECT(d.caret, 360, 236, 0, 204, "between columns 1 and 2");
        d = open.dropTarget(100, 800);
        CHECK_DROP(d, 50, 50, true, "under the block");

        const GridLayout lastOpen = grid(kItems, kStarts, kWidth, metricsFor(1), 9);
        d = lastOpen.dropTarget(300, lastOpen.totalHeight() - 2);
        CHECK_DROP(d, kItems, -1, false, "past the end with the last group open: the end");
        CHECK_RECT(d.caret, 0, lastOpen.openTracksTop() + 10 * kRow, kWidth, 0, "under its last track");
        d = lastOpen.dropTarget(300, lastOpen.openTracksTop() + 10 * kRow + 15);
        CHECK_DROP(d, kItems, -1, false, "after its last track: the end");

        // Over an estimated tile: the nearest real boundary, and the caret there. Detected [2, 8).
        const GridLayout estimated = grid(kItems, kStarts, kWidth, metricsFor(1), -1, 2, 8);
        d = estimated.dropTarget(86, 100);
        CHECK_DROP(d, 12, 12, true, "before an estimated group: the first detected one's start");
        CHECK_RECT(d.caret, 360, 16, 0, 204, "before that tile");
        d = estimated.dropTarget(262, 500);
        CHECK_DROP(d, 47, 47, true, "between estimated groups after them: where they end");
        CHECK_RECT(d.caret, 8, 456, 0, 204, "before the first estimated tile after them");
        d = estimated.dropTarget(400, 500);
        CHECK_DROP(d, kItems, -1, true, "past the last tile: the end");
        d = estimated.dropTarget(400, 100);
        CHECK_DROP(d, 12, 12, true, "before the first detected group: as found");
        d = estimated.dropTarget(500, 100);
        CHECK_DROP(d, 13, 13, true, "between detected tiles: as found");
        CHECK_RECT(d.caret, 536, 16, 0, 204, "between their tiles");

        // After the detected groups, the nearer of the first estimated group's start and the end, by tiles. Detected
        // [2, 5): groups 5 to 9 estimated, the real boundaries after them 5 (track 28) and the end (10).
        const GridLayout early = grid(kItems, kStarts, kWidth, metricsFor(1), -1, 2, 5);
        d = early.dropTarget(300, 300);
        CHECK_DROP(d, 28, 28, true, "boundary 6, one tile from 5 and four from the end: group 5's start");
        CHECK_RECT(d.caret, 184, 236, 0, 204, "before group 5's tile");
        d = early.dropTarget(500, 300);
        CHECK_DROP(d, 28, 28, true, "boundary 7, two from 5 and three from the end: group 5's start");
        d = early.dropTarget(50, 500);
        CHECK_DROP(d, kItems, -1, true, "boundary 8, three from 5 and two from the end: the end");
        CHECK_RECT(d.caret, 360, 456, 0, 204, "after the last tile, not under the pointer");
        d = early.dropTarget(262, 500);
        CHECK_DROP(d, kItems, -1, true, "boundary 9, one from the end: the end");
        d = early.dropTarget(100, 300);
        CHECK_DROP(d, 28, 28, true, "boundary 5 itself: as found");
        CHECK_RECT(d.caret, 184, 236, 0, 204, "where the pointer is");
        // A tie goes to the first estimated group's start: detected [2, 8) has boundary 9 one from 8 and one from 10,
        // as "between estimated groups after them" above.
    }

    // --- artGroupWindow: overscan, detected only, at most 48 MB ---
    {
        g_context = "art window";
        std::vector<int64_t> starts;
        for (int64_t g = 0; g < 50; g++) starts.push_back(g * 5);
        const int64_t items = 250;
        const GridLayout layout = grid(items, starts, kWidth, metricsFor(1));  // 4 columns, rows of 220
        const int pixels = art::artDecodePixels(160, 2);
        CHECK_EQ(pixels, 320, "medium at 2x");
        GridArtWindow w = layout.artGroupWindow(440, 880, 220, pixels);
        CHECK(w.visible.begin == 8 && w.visible.end == 16, "rows 2 and 3 in view");
        CHECK(w.wanted.begin == 4 && w.wanted.end == 20, "and a row each way");
        CHECK(w.wantedBytes == 16ull * 320 * 320 * 4, "the wanted bytes");

        const GridLayout detected = grid(items, starts, kWidth, metricsFor(1), -1, 10, 30);
        w = detected.artGroupWindow(440, 880, 220, pixels);
        CHECK(w.visible.begin == 10 && w.visible.end == 16, "detected only, in view");
        CHECK(w.wanted.begin == 10 && w.wanted.end == 20, "detected only, wanted");
        w = detected.artGroupWindow(0, 200, 100, pixels);
        CHECK(w.visible.empty() && w.wanted.empty() && w.visible.begin == 10, "all estimated: none, at their edge");
        const GridLayout openBlock = grid(items, starts, kWidth, metricsFor(1), 5);
        w = openBlock.artGroupWindow(openBlock.openTracksTop(), openBlock.openTracksTop() + 20, 0, pixels);
        CHECK(w.visible.empty() && w.visible.begin == 8 && w.wanted.empty(), "only the open list in view: none");

        // Album colors (openCover): the open block draws its group's wash, so its group is planned while the block is
        // in reach, its tile row or not. Group 5 holds 100 tracks, open in row 1: its block is [440, 2684), row 2 below
        // it.
        std::vector<int64_t> longStarts = {0, 5, 10, 15, 20, 25};
        for (int64_t s = 125; s < 250; s += 5) longStarts.push_back(s);
        const GridLayout longOpen = grid(items, longStarts, kWidth, metricsFor(1), 5);
        CHECK_DOUBLE_EQ(longOpen.openBlockTop() + longOpen.openBlockHeight(), 2684.0, "the long block's bottom");
        w = longOpen.artGroupWindow(1200, 1500, 150, pixels);
        CHECK(w.visible.empty() && w.wanted.empty(), "deep in the block, no openCover: none, as before");
        w = longOpen.artGroupWindow(1200, 1500, 150, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == 5 && w.visible.end == 6, "deep in the block: the open group in view");
        CHECK(w.wanted.begin == 5 && w.wanted.end == 6, "and wanted, alone");
        CHECK(w.wantedBytes == 320ull * 320 * 4, "one cover's bytes");
        w = longOpen.artGroupWindow(2300, 2600, 150, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == 5 && w.visible.end == 6, "the block's end in view: the open group");
        CHECK(w.wanted.begin == 5 && w.wanted.end == 12,
              "row 2 in the overscan: one run up to the open group, the tiles right of it in its row included");
        w = longOpen.artGroupWindow(2750, 3050, 150, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == 8 && w.visible.end == 16, "the block only in the overscan: the view as before");
        CHECK(w.wanted.begin == 5 && w.wanted.end == 20, "and the open group wanted");
        const GridArtWindow away = longOpen.artGroupWindow(3200, 3500, 150, pixels);
        w = longOpen.artGroupWindow(3200, 3500, 150, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == away.visible.begin && w.visible.end == away.visible.end &&
                  w.wanted.begin == away.wanted.begin && w.wanted.end == away.wanted.end,
              "the block out of reach: as without");
        w = longOpen.artGroupWindow(300, 600, 150, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == 4 && w.visible.end == 8, "its tile row in view: that row, as without");
        w = layout.artGroupWindow(440, 880, 220, pixels, kGridArtMaxBytes, true);
        CHECK(w.visible.begin == 8 && w.visible.end == 16 && w.wanted.begin == 4 && w.wanted.end == 20,
              "nothing open: as without");
        bool openInView = true;
        bool viewInWanted = true;
        for (double top = 0; top < longOpen.totalHeight(); top += 37) {
            const GridArtWindow a = longOpen.artGroupWindow(top, top + 300, 150, pixels, kGridArtMaxBytes, true);
            if (a.visible.begin < a.wanted.begin || a.visible.end > a.wanted.end) viewInWanted = false;
            if (top < 2684 && top + 300 > 440 && !(a.visible.begin <= 5 && a.visible.end > 5)) openInView = false;
        }
        CHECK(openInView, "every view meeting the block has the open group in view");
        CHECK(viewInWanted, "and the view inside what's wanted");

        // A cap of 10 covers: 8 in view, one each way, below first.
        const uint64_t per = 320ull * 320 * 4;
        w = layout.artGroupWindow(440, 880, 220, pixels, 10 * per);
        CHECK(w.visible.begin == 8 && w.visible.end == 16, "in view, whole");
        CHECK(w.wanted.begin == 7 && w.wanted.end == 17, "one each way");
        w = layout.artGroupWindow(440, 880, 220, pixels, 11 * per);
        CHECK(w.wanted.begin == 7 && w.wanted.end == 18, "an odd one below");
        w = layout.artGroupWindow(0, 440, 220, pixels, 10 * per);
        CHECK(w.wanted.begin == 0 && w.wanted.end == 10, "no room above: all below");
        w = layout.artGroupWindow(440, 880, 220, pixels, 4 * per);
        CHECK(w.wanted.begin == 8 && w.wanted.end == 16, "the view alone over the cap: just the view");
        CHECK(w.wantedBytes == 8 * per, "its bytes");
        CHECK(layout.artGroupWindow(0, 0, 100, pixels).wanted.empty(), "no height: nothing");
        CHECK(grid(30, {}, kWidth, metricsFor(1)).artGroupWindow(0, 500, 250, pixels).wanted.empty(),
              "no groups: no art");

        // Full-screen panels at 2x, half a screen each way: within 48 MB, the view always wanted.
        std::vector<int64_t> many;
        for (int64_t g = 0; g < 7189; g++) many.push_back(g * 7);
        const auto shared = std::make_shared<const std::vector<int64_t>>(many);
        struct Screen {
            double width, height;
        };
        const Screen screens[] = {{1440, 900}, {1512, 982}, {1728, 1117}, {1920, 1080}, {2560, 1440}};
        bool within = true;
        bool viewWanted = true;
        bool overscanned = true;
        bool bytes = true;
        uint64_t largest = 0;
        for (int64_t size = 0; size <= 2; size++) {
            const int px = art::artDecodePixels(gridCoverSide(size), 2);
            const uint64_t cover = (uint64_t)px * px * 4;
            for (const Screen &s : screens) {
                const GridLayout full(inputsFor(7189 * 7, shared, s.width, metricsFor(size)));
                for (double top = 0; top < 40 * full.tileRowHeight(); top += 37) {
                    const double bottom = top + s.height;
                    const GridArtWindow a = full.artGroupWindow(top, bottom, s.height * kGridArtOverscanScreens, px);
                    if (a.wantedBytes > kGridArtMaxBytes) within = false;
                    if (a.visible.begin < a.wanted.begin || a.visible.end > a.wanted.end) viewWanted = false;
                    if (a.wantedBytes != (uint64_t)a.wanted.length() * cover) bytes = false;
                    // Some overscan wherever the cap leaves room for a cover more.
                    if ((uint64_t)(a.visible.length() + 1) * cover <= kGridArtMaxBytes &&
                        a.wanted.length() == a.visible.length()) {
                        overscanned = false;
                    }
                    largest = std::max(largest, a.wantedBytes);
                }
            }
        }
        CHECK(within, "full screen at 2x, S, M and L: within 48 MB");
        CHECK(viewWanted, "full screen: the view inside what's wanted");
        CHECK(overscanned, "full screen: overscan where there's room");
        CHECK(bytes, "full screen: count x pixels^2 x 4");
        CHECK(largest > kGridArtMaxBytes / 2, "the cap binds somewhere");
        // L at 2x on the largest of those: the cap holds it to 78 covers.
        const GridLayout large(inputsFor(7189 * 7, shared, 2560, metricsFor(2)));
        const GridArtWindow l = large.artGroupWindow(2000, 3440, 720, art::artDecodePixels(200, 2));
        CHECK_EQ(l.wanted.length(), (int64_t)(kGridArtMaxBytes / (400ull * 400 * 4)), "L at 2x, 2560 wide: 78 covers");
        // A 6K panel's view alone at L is over 48 MB: the view, and no overscan.
        const GridLayout sixK(inputsFor(7189 * 7, shared, 3008, metricsFor(2)));
        const GridArtWindow v = sixK.artGroupWindow(2000, 3692, 846, art::artDecodePixels(200, 2));
        CHECK(v.visible.length() * 400ull * 400 * 4 > kGridArtMaxBytes, "a 6K view at L is over the cap");
        CHECK(v.wanted.begin == v.visible.begin && v.wanted.end == v.visible.end, "then just the view");
    }

    // --- pointsPerTrack and its cap ---
    {
        g_context = "points per track";
        const GridLayout layout = grid(kItems, kStarts, kWidth, metricsFor(1));
        CHECK_DOUBLE_EQ(layout.pointsPerTrack(8, 1200, kGridWindowMaxTracks), 220.0 / 32,
                        "a tile row over 4 columns of 8 tracks");
        CHECK_DOUBLE_EQ(layout.pointsPerTrack(0, 1200, kGridWindowMaxTracks), 220.0 / 4, "0 tracks a group counts 1");
        const GridLayout wide = grid(kItems, kStarts, 2560, metricsFor(1));
        CHECK_EQ(wide.columns(), 14, "14 columns");
        const double capped = wide.pointsPerTrack(kGridWindowTracksPerGroup, 2880, kGridWindowMaxTracks);
        CHECK(capped > 220.0 / 112, "2,880 points at 220 / 112 would be 1,467 tracks: capped");
        CHECK(std::ceil(2880 / capped) <= 1024, "at most 1,024 tracks");
        CHECK(std::ceil(2880 / capped) >= 1023, "and not far under");
        CHECK_DOUBLE_EQ(wide.pointsPerTrack(8, 0, 1024), 220.0 / 112, "no reach: no cap");
        bool cap = true;
        bool least = true;
        for (double w = 200; w <= 3200; w += 50) {
            for (double reach = 300; reach <= 9000; reach += 117.3) {
                const GridLayout l = grid(kItems, kStarts, w, metricsFor(0));
                const double base = l.tileRowHeight() / (l.columns() * 8.0);
                const double p = l.pointsPerTrack(8, reach, 1024);
                if (std::ceil(reach / p) > 1024) cap = false;
                if (p < base || (std::ceil(reach / base) <= 1024 && p != base)) least = false;
            }
        }
        CHECK(cap, "every width and reach: at most 1,024 tracks");
        CHECK(least, "never under the tile rows' own, and that when it fits");
        CHECK_DOUBLE_EQ(grid(30, {}, kWidth, metricsFor(1)).pointsPerTrack(8, 1200, 1024), kRow, "no groups: a row");
    }

    // --- No groups: every track a row ---
    {
        g_context = "no groups";
        const GridLayout flat = grid(30, {}, kWidth, metricsFor(1), 2);
        CHECK_EQ(flat.groupCount(), 0, "none");
        CHECK_EQ(flat.openGroup(), -1, "nothing opens");
        CHECK_DOUBLE_EQ(flat.totalHeight(), 30 * kRow, "rows from 0, no margins");
        CHECK_DOUBLE_EQ(flat.yOfIndex(5), 5 * kRow, "a track's row");
        CHECK_RECT(flat.itemRectOfIndex(5), 0, 5 * kRow, kWidth, kRow, "across the width");
        CHECK_HIT(flat.hitTest(10, 5 * kRow + 3), GridHit::Track, -1, 5, "a track");
        CHECK_HIT(flat.hitTest(10, 30 * kRow), GridHit::None, -1, -1, "past the end");
        CHECK_RECT(flat.tileRect(0), 0, 0, 0, 0, "no tiles");
        CHECK(flat.groupsBetween(0, 500).empty(), "no groups between");
        CHECK_EQ(flat.groupOf(3), -1, "no group of a track");
        GridAnchor a = flat.anchorAt(5 * kRow);
        CHECK(a.index == 5 && a.offset == 0, "anchor at a row's top");
        a = flat.anchorAt(5 * kRow + 5);
        CHECK(a.index == 6 && a.offset == -17, "anchor inside a row: the next");
        a = flat.anchorAt(700);
        CHECK(a.index == 29 && a.offset == 700 - 29 * kRow, "anchor past the end: the last");
        GridDrop d = flat.dropTarget(10, 30);
        CHECK_DROP(d, 1, 1, false, "the nearest boundary");
        CHECK_RECT(d.caret, 0, kRow, kWidth, 0, "a bar across");
        CHECK_DROP(flat.dropTarget(10, -5), 0, 0, false, "above: the first");
        CHECK_DROP(flat.dropTarget(10, 10000), 30, -1, false, "past: the end");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::Up), 4, false, -1, true, "up");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::Down), 6, false, -1, true, "down");
        CHECK_FOCUS(flat.moveFocus(0, false, GridMove::Up), 0, false, -1, false, "up at the first");
        CHECK_FOCUS(flat.moveFocus(29, false, GridMove::Down), 29, false, -1, false, "down at the last");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::PageDown, 110), 10, false, -1, true, "a page of rows");
        CHECK_FOCUS(flat.moveFocus(2, false, GridMove::PageUp, 110), 0, false, -1, true, "a page up to the first");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::Home), 0, false, -1, true, "home");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::End), 29, false, -1, true, "end");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::Left), 5, false, -1, false, "left: nothing");
        CHECK_FOCUS(flat.moveFocus(5, false, GridMove::Open), 5, false, -1, false, "open: nothing");
        CHECK_FOCUS(flat.moveFocus(-1, false, GridMove::Up), 0, false, -1, true, "no focus: the first");

        g_context = "no tracks";
        const GridLayout empty = grid(0, {}, kWidth, metricsFor(1));
        CHECK_DOUBLE_EQ(empty.totalHeight(), 0, "no height");
        CHECK_HIT(empty.hitTest(10, 0), GridHit::None, -1, -1, "nothing to hit");
        CHECK_EQ(empty.anchorAt(0).index, -1, "nothing to anchor");
        CHECK_DROP(empty.dropTarget(10, 10), 0, -1, false, "a drop: the end");
        CHECK_FOCUS(empty.moveFocus(-1, false, GridMove::Down), -1, false, -1, false, "nothing to focus");
        const GridLayout nullStarts(GridInputs{});
        CHECK_EQ(nullStarts.groupCount(), 0, "no starts at all");
    }

    // --- 7,189 groups: what each query reads ---
    {
        g_context = "7,189 groups";
        std::vector<int64_t> starts;
        int64_t items = 0;
        for (int64_t g = 0; g < 7189; g++) {
            starts.push_back(items);
            items += 1 + (g * 7) % 13;  // 1 to 13 tracks, about 7
        }
        const auto shared = std::make_shared<const std::vector<int64_t>>(starts);
        const int64_t groups = (int64_t)starts.size();
        const GridLayout layout(inputsFor(items, shared, 1400, metricsFor(1), 3600));
        CHECK_EQ(shared.use_count(), 2, "the starts are shared, not copied");
        CHECK_EQ(layout.groupCount(), 7189, "7,189 groups");
        CHECK_EQ(layout.openGroup(), 3600, "one open");
        // O(1): a start or two at most. O(log G): one binary search, ceil(log2(G + 1)) probes, and a few starts.
        const uint64_t constant = 2;
        const uint64_t logarithmic = (uint64_t)ceilLog2(groups + 1) + 4;
        uint64_t most[16] = {};
        auto note = [&](int query) {
            most[query] = std::max(most[query], layout.startReads());
            layout.resetStartReads();
        };
        layout.resetStartReads();
        const double total = layout.totalHeight();
        for (double y = -50; y < total + 50; y += total / 997) {
            const double x = std::fmod(y * 7.3, 1400);
            layout.hitTest(x, y), note(0);
            layout.groupsBetween(y, y + 900), note(1);
            layout.anchorAt(y), note(2);
            layout.dropTarget(x, y), note(3);
            layout.artGroupWindow(y, y + 900, 450, 320), note(4);
            layout.tileRowAt(y), note(5);
            layout.pointsPerTrack(8, 2400, 1024), note(6);
        }
        for (int64_t g = 0; g < groups; g += 13) {
            layout.tileRect(g), note(7);
            layout.coverRect(g), note(7);
            layout.captionRect(g), note(7);
        }
        const GridMove moves[] = {GridMove::Left, GridMove::Right, GridMove::Up,     GridMove::Down, GridMove::PageUp,
                                  GridMove::PageDown, GridMove::Home, GridMove::End, GridMove::Open, GridMove::Close};
        for (int64_t i = 0; i < items; i += 37) {
            layout.yOfIndex(i), note(8);
            layout.itemRectOfIndex(i), note(9);
            layout.groupOf(i), note(10);
            for (GridMove move : moves) {
                layout.moveFocus(i, true, move, 900), note(11);
                layout.moveFocus(i, false, move, 900), note(11);
            }
        }
        for (int64_t i = shared->at(3600); i < shared->at(3601); i++) {
            for (GridMove move : moves) layout.moveFocus(i, false, move, 900), note(11);
        }
        layout.anchorAt(total - 1), note(2);  // the end: the last item's y, a search
        const char *names[] = {"hitTest", "groupsBetween", "anchorAt", "dropTarget", "artGroupWindow", "tileRowAt",
                               "pointsPerTrack", "tile rects", "yOfIndex", "itemRectOfIndex", "groupOf", "moveFocus"};
        const bool isConstant[] = {true, true, false, true, true, true, true, true, false, false, false, false};
        for (int q = 0; q < 12; q++) {
            g_context = std::string("7,189 groups: ") + names[q];
            CHECK(most[q] <= (isConstant[q] ? constant : logarithmic), isConstant[q] ? "O(1) starts read" : "O(log G)");
        }
        g_context = "7,189 groups";
        CHECK(most[10] >= (uint64_t)ceilLog2(groups) - 1, "a search reads about log2 G");
        CHECK(most[2] <= logarithmic && most[2] > constant, "anchorAt searches only at the end");
    }

    TEST_MAIN_END();
}
