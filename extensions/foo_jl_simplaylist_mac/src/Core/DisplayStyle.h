//
//  DisplayStyle.h
//  foo_simplaylist_mac
//
//  The display style (p6-design D166-D177): List, the classic look and the default; Rows; Grid. One global setting,
//  display_style, and two options of its own, rows_group_headers and grid_tile_size. All three are kLayout settings
//  (SimPlaylistSettings.h), so a switch derives the rows again from the groups already in memory and never detects.
//
//  A style reaches the view through one fold, styledViewSettings, the identity for List, and the derive through
//  DisplayPolicy::displayStyle (GroupLayout.h). The loader accepts a style only from the commit where it can draw: List,
//  Rows and Grid. Rows draws in its own category, UI/SimPlaylistView+Rows.mm (Y6), at its own metrics; Grid in
//  UI/SimPlaylistView+Grid.mm (Y9), with its geometry from GridLayout.h.
//
//  One panel can fix its own style with the layout parameter jl_style (p7-design D221, Core/PanelHostParams.h): the
//  controller folds every load through withLayoutStyle, so that panel ignores the stored display_style.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/DisplayStyleTests.cpp.
//

#pragma once

#include "ScrollAnchorCodec.h"
#include "SimPlaylistSettings.h"

#include <algorithm>
#include <optional>

namespace simplaylist {

enum DisplayStyle : long {
    kDisplayStyleList = 0,
    kDisplayStyleRows = 1,
    kDisplayStyleGrid = 2,
};

// The stored display_style as this build reads it (D169). A style is accepted from the commit where it can draw, so no
// build shows one it can't: List, Rows (Y4) and Grid (Y9). Anything else, a later build's style after a downgrade or a
// value no build wrote, reads as List.
inline DisplayStyle acceptedDisplayStyle(long long stored) {
    switch (stored) {
        case kDisplayStyleList:
        case kDisplayStyleRows:
        case kDisplayStyleGrid:
            return static_cast<DisplayStyle>(stored);
        default:
            return kDisplayStyleList;
    }
}

// The settings a panel goes by, from the settings as loaded (jl_style, p7-design D221). With a layout style, that style in
// place of the stored display_style, which that panel ignores; the style options (List's header style, rows_group_headers,
// grid_tile_size) stay as stored, global and live. With none, the settings as they are, field by field. The controller
// folds each load through it (-loadView, -handleSettingsChanged:, the Display Style menu's check mark), so a change to the
// stored display_style diffs to nothing in a panel that has one.
inline SimPlaylistSettings withLayoutStyle(const SimPlaylistSettings &settings, std::optional<DisplayStyle> layoutStyle) {
    if (!layoutStyle) return settings;
    SimPlaylistSettings folded = settings;
    folded.displayStyle = *layoutStyle;
    return folded;
}

// rows_group_headers: 1 light (the default), 0 none, 2 Three Lines. Out of range clamps. Three Lines is a layout of the
// track row, three lines of text each side, and has no group headers: the album is on every row.
inline constexpr long kRowsLayoutThreeLines = 2;
inline long acceptedRowsGroupHeaders(long long stored) {
    return (long)std::clamp<long long>(stored, 0, kRowsLayoutThreeLines);
}
constexpr bool rowsThreeLines(long rowsGroupHeaders) {
    return rowsGroupHeaders == kRowsLayoutThreeLines;
}

// grid_tile_size: 0 small, 1 medium (the default), 2 large. Out of range clamps.
inline long acceptedGridTileSize(long long stored) {
    return (long)std::clamp<long long>(stored, 0, 2);
}

// Rows (D171), by display size: compact, normal, large, and normal's for anything else. A track row has room for the title
// over the artist beside the group's cover, which is 4 points in from the row's top and bottom. The light group header is
// one line.
// Three Lines (title, album and artist, and on the right the rating, length and last played) has three text lines to a row.
constexpr double rowsTrackHeight(long displaySize, bool threeLines = false) {
    if (threeLines) return displaySize == 0 ? 52 : displaySize == 2 ? 68 : 60;
    return displaySize == 0 ? 40 : displaySize == 2 ? 56 : 48;
}
constexpr double rowsArtSide(long displaySize, bool threeLines = false) {
    return rowsTrackHeight(displaySize, threeLines) - 8;
}
constexpr double rowsHeaderHeight(long displaySize) {
    return displaySize == 0 ? 25 : displaySize == 2 ? 32 : 28;
}

// The track row whose cover cell stands for a Rows group with rows in view (the probe's art rect, Y7). The group's first
// track row, startRow, when it is below the row that holds the view's top, topRow. Else topRow, unless the view's top is in
// the 4 points under topRow's cell (the cell's bottom, topCellBottom, at or above viewTop) and the row after topRow is still
// one of the group's track rows: then that row, whose cell is in view. When topRow is the group's last track row, a top
// under its cell keeps topRow's cell, out of view, as none of the group's cells is in view.
constexpr long rowsFirstCellRowInView(long startRow, long topRow, double topCellBottom, double viewTop,
                                      bool nextRowInGroup) {
    if (startRow > topRow) return startRow;
    return topCellBottom <= viewTop && nextRowInGroup ? topRow + 1 : topRow;
}

// Grid (D175): one cover side per tile size, small, medium, large, and medium's for anything else. 240, 320 and 400 px at
// 2x, within the art store's 512 px copy, so a resize never changes the decode size.
constexpr double gridCoverSide(long tileSize) {
    return tileSize == 0 ? 120 : tileSize == 2 ? 200 : 160;
}
// A tile's caption under its cover: two lines of the group header's text, and 4 points.
constexpr double gridCaptionHeight(double headerLineHeight) {
    return 2 * headerLineHeight + 4;
}
constexpr double kGridCoverCaptionGap = 6;  // from the cover to its caption
constexpr double kGridMinGap = 16;          // between tiles, before the spare width is spread into the gaps
constexpr double kGridMargin = 16;          // left and right of the tiles
// The open group's track list under its row of tiles: a header row a List row and 10 points tall, the tracks at List's
// row height, then this pad.
constexpr double gridOpenHeaderHeight(double rowHeight) {
    return rowHeight + 10;
}
constexpr double kGridOpenPad = 12;

// Rows and Grid have no column header and no group column (D173).
constexpr bool styleShowsColumnHeader(long style) {
    return style == kDisplayStyleList;
}
constexpr bool styleShowsGroupColumn(long style) {
    return style == kDisplayStyleList;
}

// What the view takes for the settings' style (D170). List: the settings as they are, field by field. Rows: its own row
// and header heights, and headers light (the model's header style 0) or none (3). Grid: no header rows, and List's row
// height kept for the open group's tracks. Only the view's copy changes: the controller keeps, diffs and derives from the
// settings as loaded, and the derive goes by DisplayPolicy::displayStyle.
inline SimPlaylistSettings styledViewSettings(const SimPlaylistSettings &settings) {
    SimPlaylistSettings styled = settings;
    switch (settings.displayStyle) {
        case kDisplayStyleRows:
            styled.rowHeight = rowsTrackHeight(settings.displaySize, rowsThreeLines(settings.rowsGroupHeaders));
            styled.headerHeight = rowsHeaderHeight(settings.displaySize);
            styled.headerStyle = settings.rowsGroupHeaders == 1 ? 0 : 3;
            break;
        case kDisplayStyleGrid:
            styled.headerStyle = 3;
            break;
        default:
            break;
    }
    return styled;
}

// The anchor a settings change applies (D177). Within a style, header-style changes and a preview's revert included, the
// anchor as captured. Across styles, re-based for the column header: headerGrowth is +H when it goes away, so the viewport's
// top moves up H, and -H when it comes back. The track keeps its screen y where it can, and is never above the viewport's
// top: offset = min(offset - headerGrowth, 0).
inline ScrollAnchor anchorAcrossStyles(const ScrollAnchor &anchor, bool sameStyle, double headerGrowth) {
    if (sameStyle) return anchor;
    ScrollAnchor rebased = anchor;
    rebased.offset = std::min(anchor.offset - headerGrowth, 0.0);
    return rebased;
}

// Before a style switch's re-base: the first track whose row starts at or below the viewport's top. A capture names the
// track in the row at the top, which in List and Rows can start above it (offset > 0); the next track then takes its place,
// at nextOffset, the offset it reads as if it were the first in view, which is below 0 (-[SimPlaylistView
// offsetOfPlaylistIndex:offset:]). None for the last track: it stays. So no switch loses a positive offset to the re-base's
// clamp (Grid's capture does the same by itself, D177). In Rows the row at the top after a switch is often the track above
// the anchor's, and this names the anchor's track again, so a round trip with no scroll, List -> Rows light -> Rows none ->
// List as the styles trial runs it, comes back to the same track and offset from a track row's top at the viewport's top
// (offset 0). From anywhere else it can land off, as p6-design section 2.4 accepts for a partly scrolled-off first row: List
// pads short groups for their art and has header rows, Rows has no padding and Rows none no header rows, so the gap from a
// track to its neighbour isn't the same in each. A row partly above the top with the next track right below it in List
// comes back, unless 2 points or less of it are hidden (List's row and column header less Rows' row, at the default sizes)
// and then it lands that little off. One with padding or a header row after it, or header or padding rows in view above the
// first track (offset < 0), can land off by as much as those rows' height. DisplayStyleTests has a case of each.
inline ScrollAnchor anchorAtOrBelowTop(const ScrollAnchor &captured, std::optional<double> nextOffset) {
    if (!(captured.offset > 0) || !nextOffset) return captured;
    return ScrollAnchor{captured.index + 1, *nextOffset};
}

}  // namespace simplaylist
