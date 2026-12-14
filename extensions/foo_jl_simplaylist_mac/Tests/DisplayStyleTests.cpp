//
//  DisplayStyleTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for DisplayStyle.h: List's fold is the identity, field by field, over the settings the loader makes; what the
//  loader accepts and clamps; the Rows and Grid metrics, with the row whose cover cell the probe takes for a Rows group at
//  the view's top; and the anchor across styles (D177), with the first track at or below the top that a switch starts from.
//  jl_style's fold (W8, D221): with no layout style the settings field by field, in every stored style; with one, that
//  style and every other field as loaded, so a stored style change folds to the same settings.
//  Compiled standalone (no SDK, no Foundation); gating phase of Scripts/build.sh.
//

#include "../src/Core/DisplayStyle.h"
#include "TestHarness.h"

#include <climits>
#include <string>

using namespace simplaylist;

namespace {

// Every field, so a new one stops this compiling, next to the comparison it needs a line in. The same size as the checks in
// SimPlaylistSettings.mm and its test.
static_assert(sizeof(SimPlaylistSettings) == 192 + sizeof(AppearanceOverrides), "A settings field changed: compare it below, then update this");

void checkSameFieldsAt(const SimPlaylistSettings &got, const SimPlaylistSettings &want, const char *file, int line) {
    struct Mismatch {
        const char *field;
        bool same;
    };
    const Mismatch fields[] = {
        {"headerPattern", got.headerPattern == want.headerPattern},
        {"subgroupPattern", got.subgroupPattern == want.subgroupPattern},
        {"groupPattern", got.groupPattern == want.groupPattern},
        {"rowHeight", got.rowHeight == want.rowHeight},
        {"albumArtSize", got.albumArtSize == want.albumArtSize},
        {"headerHeight", got.headerHeight == want.headerHeight},
        {"headerStyle", got.headerStyle == want.headerStyle},
        {"inlineSpacingRows", got.inlineSpacingRows == want.inlineSpacingRows},
        {"displayStyle", got.displayStyle == want.displayStyle},
        {"rowsGroupHeaders", got.rowsGroupHeaders == want.rowsGroupHeaders},
        {"gridTileSize", got.gridTileSize == want.gridTileSize},
        {"queueStyle", got.queueStyle == want.queueStyle},
        {"displaySize", got.displaySize == want.displaySize},
        {"groupHeaderSpacing", got.groupHeaderSpacing == want.groupHeaderSpacing},
        {"headerBarSize", got.headerBarSize == want.headerBarSize},
        {"accentMode", got.accentMode == want.accentMode},
        {"showFirstSubgroup", got.showFirstSubgroup == want.showFirstSubgroup},
        {"hideSingleSubgroup", got.hideSingleSubgroup == want.hideSingleSubgroup},
        {"nowPlayingShading", got.nowPlayingShading == want.nowPlayingShading},
        {"dimParentheses", got.dimParentheses == want.dimParentheses},
        {"showGroupDuration", got.showGroupDuration == want.showGroupDuration},
        {"glass", got.glass == want.glass},
        {"debugRendering", got.debugRendering == want.debugRendering},
        {"dragToFinderMove", got.dragToFinderMove == want.dragToFinderMove},
        {"albumColors", got.albumColors == want.albumColors},
        {"rowsShowRating", got.rowsShowRating == want.rowsShowRating},
    };
    static_assert(sizeof(fields) / sizeof(fields[0]) == 26, "a line per field");
    for (const Mismatch &field : fields) {
        g_checks++;
        if (!field.same) FAIL_AT(file, line, "%s differs", field.field);
    }
}
#define CHECK_SAME_FIELDS(got, want) checkSameFieldsAt(got, want, __FILE__, __LINE__)

// What the loader makes of the stored values, with every field not at its default, so a fold that reset one would show.
SimPlaylistSettings loaded(long displaySize, long headerStyle, long spacing, double art) {
    static const double kRowHeights[] = {19, 22, 26};  // fb2k_ui::rowHeight's, or near enough: any will do
    SimPlaylistSettings s;
    s.headerPattern = "%album artist% - %album%";
    s.subgroupPattern = "%discnumber%";
    s.groupPattern = "[%album%]";
    s.showFirstSubgroup = false;
    s.displaySize = displaySize;
    s.groupHeaderSpacing = spacing;
    s.headerStyle = headerStyle;
    s.rowHeight = kRowHeights[displaySize];
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    s.albumArtSize = art;
    s.inlineSpacingRows = 2;
    s.hideSingleSubgroup = true;
    s.displayStyle = kDisplayStyleList;
    s.rowsGroupHeaders = 0;
    s.gridTileSize = 2;
    s.queueStyle = 1;
    s.headerBarSize = 2;
    s.accentMode = 1;
    s.nowPlayingShading = false;
    s.dimParentheses = false;
    s.showGroupDuration = true;
    s.glass = true;
    s.debugRendering = true;
    s.dragToFinderMove = true;
    s.albumColors = true;
    s.rowsShowRating = false;
    return s;
}

void checkAnchorAt(const ScrollAnchor &got, size_t index, double offset, const char *what, const char *file, int line) {
    g_checks++;
    if (got.index != index || got.offset != offset) {
        FAIL_AT(file, line, "%s: track %zu at %.17g, expected track %zu at %.17g", what, got.index, got.offset, index, offset);
    }
}
#define CHECK_ANCHOR(got, index, offset, what) checkAnchorAt(got, index, offset, what, __FILE__, __LINE__)

}  // namespace

int main() {
    {
        g_context = "List is the identity";
        for (long displaySize = 0; displaySize <= 2; displaySize++) {
            for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
                for (long spacing = 0; spacing <= 2; spacing++) {
                    for (double art : {0.0, 64.0, 154.0, 300.0}) {
                        g_context = "List is the identity: size " + std::to_string(displaySize) + " style " +
                                    std::to_string(headerStyle) + " spacing " + std::to_string(spacing) + " art " +
                                    std::to_string((int)art);
                        const SimPlaylistSettings settings = loaded(displaySize, headerStyle, spacing, art);
                        CHECK_SAME_FIELDS(styledViewSettings(settings), settings);
                        // And with the Rows and Grid options the other way round: List has no use for them.
                        SimPlaylistSettings flipped = settings;
                        flipped.rowsGroupHeaders = 1;
                        flipped.gridTileSize = 0;
                        CHECK_SAME_FIELDS(styledViewSettings(flipped), flipped);
                    }
                }
            }
        }
        // The defaults too, as an updated install with no keys has them.
        const SimPlaylistSettings defaults;
        CHECK_SAME_FIELDS(styledViewSettings(defaults), defaults);
    }

    {
        g_context = "withLayoutStyle: none is the identity";
        for (long stored = 0; stored <= 2; stored++) {
            for (long displaySize = 0; displaySize <= 2; displaySize++) {
                SimPlaylistSettings settings = loaded(displaySize, 1, 1, 64.0);
                settings.displayStyle = stored;
                settings.rowsGroupHeaders = displaySize == 1 ? 0 : 1;
                settings.gridTileSize = displaySize;
                CHECK_SAME_FIELDS(withLayoutStyle(settings, std::nullopt), settings);
            }
        }
        const SimPlaylistSettings defaults;
        CHECK_SAME_FIELDS(withLayoutStyle(defaults, std::nullopt), defaults);
    }

    {
        g_context = "withLayoutStyle: the layout's style over the stored one";
        for (long pinned = 0; pinned <= 2; pinned++) {
            for (long stored = 0; stored <= 2; stored++) {
                g_context = "withLayoutStyle: layout " + std::to_string(pinned) + " over stored " + std::to_string(stored);
                SimPlaylistSettings settings = loaded(2, 3, 2, 154.0);
                settings.displayStyle = stored;
                settings.rowsGroupHeaders = 0;
                settings.gridTileSize = 2;
                const SimPlaylistSettings folded = withLayoutStyle(settings, static_cast<DisplayStyle>(pinned));
                CHECK_EQ(folded.displayStyle, pinned, "the layout's style");
                SimPlaylistSettings want = settings;
                want.displayStyle = pinned;
                // Every other field as loaded, the style options included: they stay global.
                CHECK_SAME_FIELDS(folded, want);
                // So a change of the stored style alone folds to the same settings, and the panel diffs to nothing.
                SimPlaylistSettings other = settings;
                other.displayStyle = (stored + 1) % 3;
                CHECK_SAME_FIELDS(withLayoutStyle(other, static_cast<DisplayStyle>(pinned)), folded);
            }
        }
        // The view's fold comes after it: Grid's metrics from a Grid layout over a stored List.
        SimPlaylistSettings list = loaded(1, 0, 1, 64.0);
        list.displayStyle = kDisplayStyleList;
        const SimPlaylistSettings grid = styledViewSettings(withLayoutStyle(list, kDisplayStyleGrid));
        CHECK_EQ(grid.displayStyle, kDisplayStyleGrid, "Grid");
        CHECK_EQ(grid.headerStyle, 3, "Grid's view has no header rows");
    }

    {
        g_context = "accepted style";
        // A style from the commit where it can draw (D169): Rows from Y4, Grid from Y9.
        const struct {
            long long stored;
            long expected;
            const char *what;
        } kStyles[] = {
            {0, kDisplayStyleList, "List"},
            {1, kDisplayStyleRows, "Rows"},
            {2, kDisplayStyleGrid, "Grid"},
            {3, kDisplayStyleList, "a later build's style"},
            {-1, kDisplayStyleList, "below the range"},
            {LLONG_MAX, kDisplayStyleList, "far above"},
            {LLONG_MIN, kDisplayStyleList, "far below"},
        };
        for (const auto &row : kStyles) CHECK_EQ(acceptedDisplayStyle(row.stored), row.expected, row.what);

        g_context = "clamped options";
        const struct {
            long long stored;
            long headers;
            long tiles;
            const char *what;
        } kOptions[] = {
            {0, 0, 0, "none, small"},
            {1, 1, 1, "light, medium"},
            {2, 2, 2, "three lines, large"},
            {3, 2, 2, "above both"},
            {-1, 0, 0, "below both"},
            {LLONG_MAX, 2, 2, "far above"},
            {LLONG_MIN, 0, 0, "far below"},
        };
        for (const auto &row : kOptions) {
            CHECK_EQ(acceptedRowsGroupHeaders(row.stored), row.headers, row.what);
            CHECK_EQ(acceptedGridTileSize(row.stored), row.tiles, row.what);
        }
        CHECK_EQ(acceptedDisplayStyle(simplaylist_config::kDefaultDisplayStyle), kDisplayStyleList, "the default style");
        CHECK_EQ(acceptedRowsGroupHeaders(simplaylist_config::kDefaultRowsGroupHeaders), 1, "the default headers, light");
        CHECK_EQ(acceptedGridTileSize(simplaylist_config::kDefaultGridTileSize), 1, "the default tiles, medium");
    }

    {
        g_context = "Rows metrics";
        const double kTracks[] = {40, 48, 56};
        const double kArt[] = {32, 40, 48};
        const double kHeaders[] = {25, 28, 32};
        for (long size = 0; size <= 2; size++) {
            CHECK_DOUBLE_EQ(rowsTrackHeight(size), kTracks[size], "track row");
            CHECK_DOUBLE_EQ(rowsArtSide(size), kArt[size], "cover");
            CHECK_DOUBLE_EQ(rowsHeaderHeight(size), kHeaders[size], "light header");
            CHECK(rowsHeaderHeight(size) < rowsTrackHeight(size), "a header shorter than a row");
        }
        CHECK_DOUBLE_EQ(rowsTrackHeight(7), 48, "an unknown size is normal");

        // Three Lines: three text lines to a row, so a taller row and cover at every size, and the same header.
        g_context = "Rows' Three Lines metrics";
        const double kThree[] = {52, 60, 68};
        for (long size = 0; size <= 2; size++) {
            CHECK_DOUBLE_EQ(rowsTrackHeight(size, true), kThree[size], "three lines' track row");
            CHECK_DOUBLE_EQ(rowsArtSide(size, true), kThree[size] - 8, "its cover, 4 points in from the row's top and bottom");
            CHECK(rowsTrackHeight(size, true) > rowsTrackHeight(size), "taller than two lines");
            CHECK_DOUBLE_EQ(rowsTrackHeight(size, false), rowsTrackHeight(size), "two lines by default");
        }
        CHECK_DOUBLE_EQ(rowsTrackHeight(7, true), 60, "an unknown size is normal");
        CHECK(rowsThreeLines(2) && !rowsThreeLines(0) && !rowsThreeLines(1), "only the value 2 is Three Lines");
        CHECK_DOUBLE_EQ(rowsHeaderHeight(-1), 28, "and below the range");

        // The probe's art rect (Y7): a cell is 4 points in from its row's top and bottom, as the draw puts it, so a view
        // whose top is in a row's bottom 4 points shows none of that row's cell, and the group's next row stands for it.
        g_context = "Rows' first cell in view";
        for (long size = 0; size <= 2; size++) {
            const double row = rowsTrackHeight(size);
            const double side = rowsArtSide(size);
            const auto cellBottom = [&](long r) { return r * row + (row - side) / 2 + side; };
            // A group whose track rows are 3 to 9, and the view's top anywhere in row 5, every half point.
            int nextRows = 0;
            for (double top = 5 * row; top < 6 * row; top += 0.5) {
                g_context = "Rows' first cell in view: size " + std::to_string(size) + ", top " + std::to_string(top);
                const long got = rowsFirstCellRowInView(3, 5, cellBottom(5), top, true);
                CHECK(cellBottom(got) > top, "the cell reaches below the view's top");
                CHECK_EQ(got, cellBottom(5) > top ? 5 : 6, "the top row's own cell while it reaches below the top");
                if (got == 6) nextRows++;
                CHECK_EQ(rowsFirstCellRowInView(5, 5, cellBottom(5), top, true), got, "the group's first row holds the top");
                CHECK_EQ(rowsFirstCellRowInView(3, 5, cellBottom(5), top, false), 5,
                         "the group's last row holds the top: its cell, as none of the group's others is in view");
                CHECK_EQ(rowsFirstCellRowInView(7, 5, cellBottom(5), top, true), 7, "a group below the top row: its first");
            }
            g_context = "Rows' first cell in view: size " + std::to_string(size);
            CHECK_EQ(nextRows, 8, "the next row for the bottom 4 points of the top row");
        }
        g_context = "Rows' first cell in view: normal size";
        CHECK_EQ(rowsFirstCellRowInView(3, 5, 284, 283.5, true), 5, "half a point of the cell in view");
        CHECK_EQ(rowsFirstCellRowInView(3, 5, 284, 284, true), 6, "the cell's bottom at the top: the next row's");
        CHECK_EQ(rowsFirstCellRowInView(3, 5, 284, 287.5, true), 6, "the last half point of the row");

        g_context = "Grid metrics";
        CHECK_DOUBLE_EQ(gridCoverSide(0), 120, "small");
        CHECK_DOUBLE_EQ(gridCoverSide(1), 160, "medium");
        CHECK_DOUBLE_EQ(gridCoverSide(2), 200, "large");
        CHECK_DOUBLE_EQ(gridCoverSide(5), 160, "an unknown size is medium");
        CHECK(gridCoverSide(2) * 2 <= 512, "large at 2x within the store's copy");
        CHECK_DOUBLE_EQ(gridCaptionHeight(15), 34, "two lines and 4");
        CHECK_DOUBLE_EQ(gridOpenHeaderHeight(22), 32, "a List row and 10");
        CHECK_DOUBLE_EQ(kGridCoverCaptionGap, 6, "cover to caption");
        CHECK_DOUBLE_EQ(kGridMinGap, 16, "least gap");
        CHECK_DOUBLE_EQ(kGridMargin, 16, "margin");
        CHECK_DOUBLE_EQ(kGridOpenPad, 12, "open pad");

        g_context = "chrome";
        CHECK(styleShowsColumnHeader(kDisplayStyleList) && styleShowsGroupColumn(kDisplayStyleList), "List shows both");
        CHECK(!styleShowsColumnHeader(kDisplayStyleRows) && !styleShowsGroupColumn(kDisplayStyleRows), "Rows neither");
        CHECK(!styleShowsColumnHeader(kDisplayStyleGrid) && !styleShowsGroupColumn(kDisplayStyleGrid), "Grid neither");
    }

    {
        // Not reachable before Y4 and Y9, which accept the styles: what the fold makes of them meanwhile.
        g_context = "Rows' fold";
        for (long size = 0; size <= 2; size++) {
            SimPlaylistSettings rows = loaded(size, 1, 2, 154);
            rows.displayStyle = kDisplayStyleRows;
            rows.rowsGroupHeaders = 1;
            SimPlaylistSettings want = rows;
            want.rowHeight = rowsTrackHeight(size);
            want.headerHeight = rowsHeaderHeight(size);
            want.headerStyle = 0;
            CHECK_SAME_FIELDS(styledViewSettings(rows), want);

            rows.rowsGroupHeaders = 0;
            want.rowsGroupHeaders = 0;
            want.headerStyle = 3;
            CHECK_SAME_FIELDS(styledViewSettings(rows), want);

            // Three Lines: no group headers, and its taller row.
            rows.rowsGroupHeaders = kRowsLayoutThreeLines;
            want.rowsGroupHeaders = kRowsLayoutThreeLines;
            want.rowHeight = rowsTrackHeight(size, true);
            want.headerStyle = 3;
            CHECK_SAME_FIELDS(styledViewSettings(rows), want);
        }

        g_context = "Grid's fold";
        for (long headerStyle = 0; headerStyle <= 3; headerStyle++) {
            SimPlaylistSettings grid = loaded(1, headerStyle, 1, 64);
            grid.displayStyle = kDisplayStyleGrid;
            SimPlaylistSettings want = grid;
            want.headerStyle = 3;
            CHECK_SAME_FIELDS(styledViewSettings(grid), want);
        }
    }

    {
        g_context = "anchor across styles";
        const ScrollAnchor above{1503, -300};
        const ScrollAnchor below{1503, 15};
        const double header = 22;
        for (double growth : {header, -header, 0.0}) {
            CHECK_ANCHOR(anchorAcrossStyles(above, true, growth), 1503, -300, "the same style: as captured");
            CHECK_ANCHOR(anchorAcrossStyles(below, true, growth), 1503, 15, "a positive offset too");
        }
        CHECK_ANCHOR(anchorAcrossStyles(above, false, header), 1503, -322, "the header goes: the track stays put on screen");
        CHECK_ANCHOR(anchorAcrossStyles(above, false, -header), 1503, -278, "it comes back");
        CHECK_ANCHOR(anchorAcrossStyles(below, false, header), 1503, -7, "partly above the top: down into view");
        CHECK_ANCHOR(anchorAcrossStyles(below, false, -header), 1503, 0, "never above the viewport's top");
        CHECK_ANCHOR(anchorAcrossStyles(below, false, 0), 1503, 0, "Rows and Grid, no header either side");
        CHECK_ANCHOR(anchorAcrossStyles(ScrollAnchor{0, -5}, false, 0), 0, -5, "already in view: kept");
    }

    {
        g_context = "the first track at or below the top";
        CHECK_ANCHOR(anchorAtOrBelowTop(ScrollAnchor{1503, 20}, -28.0), 1504, -28, "partly above the top: the next track");
        CHECK_ANCHOR(anchorAtOrBelowTop(ScrollAnchor{1503, 20}, std::nullopt), 1503, 20, "the last track stays");
        CHECK_ANCHOR(anchorAtOrBelowTop(ScrollAnchor{1503, 0}, -48.0), 1503, 0, "at the top: kept");
        CHECK_ANCHOR(anchorAtOrBelowTop(ScrollAnchor{1503, -300}, -348.0), 1503, -300, "below the top: kept");

        // List -> Rows light -> Rows none -> List with no scroll, as the controller runs it: header 28, Rows' rows 48 with
        // no header row between track 1503 and the one above it. Each step's capture is what the view reads where the
        // step before left it.
        g_context = "a round trip through Rows";
        const double header = 28;
        const ScrollAnchor list{1503, 0};
        const ScrollAnchor intoRows = anchorAcrossStyles(anchorAtOrBelowTop(list, -22.0), false, header);
        CHECK_ANCHOR(intoRows, 1503, -28, "into Rows: the track where it was on screen, the header gone");
        // Rows reads the track above, 20 points of it above the top. Light to none is the same style: as captured.
        const ScrollAnchor rowsCapture{1502, 48 - header};
        CHECK_ANCHOR(anchorAcrossStyles(rowsCapture, true, 0), 1502, 20, "within Rows: as captured");
        // Back to List: the track below the top again, then the header back.
        const ScrollAnchor backToList = anchorAcrossStyles(anchorAtOrBelowTop(rowsCapture, -header), false, -header);
        CHECK_ANCHOR(backToList, list.index, list.offset, "back in List: the same track and offset");
        // Control: without the step to the track below the top, the clamp loses it.
        CHECK_ANCHOR(anchorAcrossStyles(rowsCapture, false, -header), 1502, 0, "the clamp alone names the track above");

        g_context = "a row partly above the top, through Rows";
        // List's row 1503 is 10 points above the top, so 1504 starts 12 below it (22-point rows). Into Rows that is 40
        // below; Rows' capture names 1503, 8 points above; back in List, 1504 at 12 below: the same pixels as at first.
        const ScrollAnchor partly = anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 10}, -12.0), false, header);
        CHECK_ANCHOR(partly, 1504, -40, "into Rows");
        const ScrollAnchor back = anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 8}, -40.0), false, -header);
        CHECK_ANCHOR(back, 1504, -12, "back in List: the row below the one partly above, where it was");

        // Where the round trip doesn't come back (DisplayStyle.h), as the code has it.
        g_context = "a row 2 points above the top, through Rows";
        // 1504 is 20 below the top in List, so 48 in Rows: Rows' top is 1503's row top, which reads 1503 at 0, and the
        // step back keeps it. The clamp puts it at 0 in List, 2 points lower than at first.
        const ScrollAnchor slight = anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 2}, -20.0), false, header);
        CHECK_ANCHOR(slight, 1504, -48, "into Rows: a Rows row below the top");
        CHECK_ANCHOR(anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 0}, -48.0), false, -header), 1503, 0,
                     "back in List: 1503 at the top, 2 points off");

        g_context = "a padded group's last row partly above the top, through Rows";
        // 1503 ends a group of two that List pads with 2 rows for 64-point art (GroupPadding.h), then 1504's group header,
        // 28: 1504 is 22 + 44 + 28 = 94 below 1503's row top in List. Rows has no padding.
        const ScrollAnchor padded = anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 10}, 10 - 94.0), false, header);
        CHECK_ANCHOR(padded, 1504, -112, "into Rows: 1504 where it was on screen");
        // Rows light: 1504's header 84 to 112 below the top, 1503 36 to 84, 1502 from 12 above it. Rows names 1502 at 12;
        // Rows none, the same style, puts it there, with 1503 right below it at 36.
        const ScrollAnchor paddedBack =
            anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1502, 12}, 12 - 48.0), false, -header);
        CHECK_ANCHOR(paddedBack, 1503, -8, "back in List: 1503 8 below the top, 18 points lower than at first");

        g_context = "a header row in view at the top, through Rows";
        // 1504's group header wholly in view at List's top: List names 1504 at -28. In Rows light the header is 28 to 56
        // below the top, and 20 points of 1503 above it are hidden. Rows none, the same style, keeps 1503 there, and 1504
        // follows it with no header, 28 below the top. Back in List the clamp takes the header's 28 points.
        const ScrollAnchor headerTop = anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1504, -28}, -50.0), false, header);
        CHECK_ANCHOR(headerTop, 1504, -56, "into Rows");
        CHECK_ANCHOR(anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 20}, -28.0), false, -header), 1504, 0,
                     "back in List through Rows none: 1504 at the top, its header above it");
        // Control: straight back from Rows light, where 1504 is still 56 below the top, it comes back.
        CHECK_ANCHOR(anchorAcrossStyles(anchorAtOrBelowTop(ScrollAnchor{1503, 20}, -56.0), false, -header), 1504, -28,
                     "back in List from Rows light: its header in view again");
    }

    TEST_MAIN_END();
}
