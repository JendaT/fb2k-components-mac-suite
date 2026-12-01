//
//  GridLayout.h
//  foo_simplaylist_mac
//
//  The Grid style's geometry (p6-design 2.2, D172): one tile per group, in rows of as many columns as the width holds,
//  and under the open group's row of tiles that group's tracks as a list. Grid feeds PlaylistLayoutModel with no header
//  rows, no padding and no subgroups, so a model row is a playlist index and the row API keeps its meaning; this holds
//  only what's Grid's own: the pixels, the hit test, the keys' moves, the drops (D181), the art window (D175) and the
//  detection window's points per track (D178).
//
//  Across: columns = max(1, floor((W - 2 margin + minGap) / (side + minGap))). The spare width goes into the gaps, so
//  the first column starts at the margin and the last ends at the margin. One column has no gap and starts at the
//  margin.
//
//  Down: a tile row is minGap, the cover, coverCaptionGap and the caption, the same height at any width, so the
//  document is only taller or shorter when the column count changes, or a group opens or closes. Under the open group's
//  tile row comes its block: a header, its tracks at List's row height, a pad. After the last tile row, minGap.
//
//  No groups: every track is a row at the row height from y 0, the full width, as List draws an ungrouped list.
//
//  Estimated groups (outside the detected range, GroupLayout.h) are tiles like any other, which the view draws as
//  outlines: they're never hit, never opened and never planned for art. Keys can focus one, as List's keys go through
//  estimated groups too.
//
//  Every query is O(1), except finding the group of a track, a binary search over the group starts, O(log G). The
//  starts are shared, so the view copies them once per layout generation and a rebuild for a width or the open group
//  copies nothing. The view's coordinates: y grows down.
//
//  Header-only, standard library only: no Foundation, no AppKit, no SDK, so another component's grid can take it (N4).
//  The metrics come in as a struct, so this has no dependency on the settings: the view fills it from DisplayStyle.h's
//  Grid constants. Tested by Tests/GridLayoutTests.cpp.
//

#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

namespace simplaylist {

// Points, in the view's flipped coordinates.
struct GridRect {
    double x = 0;
    double y = 0;
    double width = 0;
    double height = 0;

    double maxX() const { return x + width; }
    double maxY() const { return y + height; }
};

// DisplayStyle.h's Grid constants for the tile size and the display size: gridCoverSide, gridCaptionHeight,
// kGridCoverCaptionGap, kGridMinGap, kGridMargin, List's row height, gridOpenHeaderHeight and kGridOpenPad.
struct GridMetrics {
    double coverSide = 0;
    double captionHeight = 0;
    double coverCaptionGap = 0;
    double minGap = 0;
    double margin = 0;
    double rowHeight = 0;         // the open group's tracks, and every track with no groups
    double openHeaderHeight = 0;
    double openPad = 0;
};

struct GridInputs {
    long itemCount = 0;
    // Ascending, the first 0, every one below itemCount: the model's precondition (PlaylistLayoutModel.h), estimated
    // groups included. Null or empty: no groups.
    std::shared_ptr<const std::vector<long>> groupStarts;
    // The detected groups, [detectedBegin, detectedEnd), as group indices (DisplayLayout::detectedGroups).
    long detectedBegin = 0;
    long detectedEnd = 0;
    double contentWidth = 0;
    GridMetrics metrics;
    // A group index, or -1. Only a detected group opens: anything else counts as none.
    long openGroup = -1;
};

struct GridHit {
    enum Kind { None, Tile, OpenHeader, Track };
    Kind kind = None;
    long group = -1;  // Tile and OpenHeader; the open group for a Track in it; -1 with no groups
    long index = -1;  // the group's first track for Tile and OpenHeader, the track for Track
};

// The item index and how far the viewport's top is below its top (ScrollAnchor's sense).
struct GridAnchor {
    long index = -1;
    double offset = 0;
};

enum class GridMove { Left, Right, Up, Down, PageUp, PageDown, Home, End, Open, Close };

// A focus is a tile, named by its group's first track, or a track of the open group. openGroup is the group open after
// the move, which only Open and Close change. moved is false when nothing changed, and then the rest is what was given.
struct GridFocus {
    long index = -1;
    bool onTile = false;
    long openGroup = -1;
    bool moved = false;
};

// Where a drop goes. row is the model row to insert before, itemCount for the end, as -[PlaylistLayoutModel
// dropPositionNearY:radius:] gives it; index is the playlist index to insert at, -1 for the end, as
// -insertionPlaylistIndexForDropRow: gives it for that row. The caret is a line: between tiles a vertical one (zero
// width), between the open group's tracks a horizontal bar across the width (zero height).
struct GridDrop {
    long row = 0;
    long index = -1;
    bool vertical = false;
    GridRect caret;
};

// Group indices, [begin, end).
struct GridGroupRange {
    long begin = 0;
    long end = 0;

    long length() const { return end - begin; }
    bool empty() const { return end <= begin; }
};

// What -[SimPlaylistView prepareArtForDraw] passes on: wanted holds visible, both detected groups only.
struct GridArtWindow {
    GridGroupRange wanted;
    GridGroupRange visible;
    uint64_t wantedBytes = 0;  // wanted's count x pixels^2 x 4
};

// D175: art overscan of half a screen each way, as long as the panel's wanted covers stay within 48 MB.
inline constexpr double kGridArtOverscanScreens = 0.5;
inline constexpr uint64_t kGridArtMaxBytes = uint64_t(48) * 1024 * 1024;
// D178: the detection window counts 8 tracks to a tile and reads no more than 1,024 tracks after its target. The 64
// before it (kWindowTracksBefore) and whole groups at either end come on top, so this caps its reach, not its size.
inline constexpr long kGridWindowTracksPerGroup = 8;
inline constexpr long kGridWindowMaxTracks = 1024;

class GridLayout {
public:
    explicit GridLayout(GridInputs inputs) : m_in(std::move(inputs)) {
        GridMetrics &m = m_in.metrics;
        m.coverSide = std::max(finite(m.coverSide), 1.0);
        m.rowHeight = std::max(finite(m.rowHeight), 1.0);
        m.captionHeight = std::max(finite(m.captionHeight), 0.0);
        m.coverCaptionGap = std::max(finite(m.coverCaptionGap), 0.0);
        m.minGap = std::max(finite(m.minGap), 0.0);
        m.margin = std::max(finite(m.margin), 0.0);
        m.openHeaderHeight = std::max(finite(m.openHeaderHeight), 0.0);
        m.openPad = std::max(finite(m.openPad), 0.0);
        m_in.contentWidth = std::max(finite(m_in.contentWidth), 0.0);

        m_itemCount = std::max(m_in.itemCount, 0L);
        m_groups = (m_itemCount > 0 && m_in.groupStarts) ? (long)m_in.groupStarts->size() : 0;
        m_detectedBegin = std::clamp(m_in.detectedBegin, 0L, m_groups);
        m_detectedEnd = std::clamp(m_in.detectedEnd, m_detectedBegin, m_groups);

        const double usable = m_in.contentWidth - 2 * m.margin;
        const double fit = std::floor((usable + m.minGap) / (m.coverSide + m.minGap));
        m_columns = (long)std::clamp(fit, 1.0, 1e6);
        m_gapX = m_columns > 1 ? (usable - m_columns * m.coverSide) / (m_columns - 1) : 0;
        m_tileRowHeight = m.minGap + m.coverSide + m.coverCaptionGap + m.captionHeight;
        m_tileRows = (m_groups + m_columns - 1) / m_columns;

        if (m_in.openGroup >= m_detectedBegin && m_in.openGroup < m_detectedEnd) {
            m_open = m_in.openGroup;
            m_openRow = m_open / m_columns;
            m_openStart = start(m_open);
            m_openEnd = groupEnd(m_open);
            m_openTracks = std::max(m_openEnd - m_openStart, 0L);
            m_blockHeight = m.openHeaderHeight + m_openTracks * m.rowHeight + m.openPad;
        }
        m_gridBottom = m_tileRows * m_tileRowHeight + m_blockHeight;
        m_totalHeight = m_groups > 0 ? m_gridBottom + m.minGap : m_itemCount * m.rowHeight;
        m_reads = 0;  // what the queries read, not the build
    }

    // --- The inputs, as taken ---

    long itemCount() const { return m_itemCount; }
    long groupCount() const { return m_groups; }
    const GridMetrics &metrics() const { return m_in.metrics; }
    double contentWidth() const { return m_in.contentWidth; }
    bool isDetected(long group) const { return group >= m_detectedBegin && group < m_detectedEnd; }
    // The detected groups, [detectedBegin, detectedEnd), as taken: within the groups, and empty with none.
    long detectedBegin() const { return m_detectedBegin; }
    long detectedEnd() const { return m_detectedEnd; }
    long openGroup() const { return m_open; }

    // --- Across and down ---

    long columns() const { return m_columns; }
    // Between two tiles of a row: minGap and the spare width's share. 0 with one column.
    double gapX() const { return m_gapX; }
    double tileX(long column) const { return m_in.metrics.margin + column * (m_in.metrics.coverSide + m_gapX); }
    double tileRowHeight() const { return m_tileRowHeight; }
    long tileRows() const { return m_tileRows; }
    long openRow() const { return m_openRow; }
    double rowTop(long row) const {
        return row * m_tileRowHeight + (m_open >= 0 && row > m_openRow ? m_blockHeight : 0);
    }
    // The open block: header, tracks, pad. 0 high, at 0, with no group open.
    double openBlockTop() const { return m_open >= 0 ? (m_openRow + 1) * m_tileRowHeight : 0; }
    double openBlockHeight() const { return m_blockHeight; }
    double openTracksTop() const { return m_open >= 0 ? openBlockTop() + m_in.metrics.openHeaderHeight : 0; }
    double totalHeight() const { return m_totalHeight; }

    // The tile row that y is in, its gap above the cover included, or -1: above 0, in the open block, below the last.
    long tileRowAt(double y) const {
        if (m_groups == 0 || !(y >= 0) || y >= m_gridBottom) return -1;
        if (m_open >= 0 && y >= openBlockTop()) {
            if (y < openBlockTop() + m_blockHeight) return -1;
            return std::min((long)std::floor((y - m_blockHeight) / m_tileRowHeight), m_tileRows - 1);
        }
        return std::min((long)std::floor(y / m_tileRowHeight), m_tileRows - 1);
    }

    // --- Groups and tracks ---

    long groupStart(long group) const { return group >= 0 && group < m_groups ? start(group) : -1; }
    // Where the group's tracks end: the next group's start, or the item count.
    long groupEnd(long group) const { return group + 1 < m_groups ? start(group + 1) : m_itemCount; }
    // The group a track is in, by a binary search; -1 with no groups or for no track.
    long groupOf(long index) const {
        if (m_groups == 0 || index < 0 || index >= m_itemCount) return -1;
        long low = 0;
        long high = m_groups;  // the first group starting after index is in [low, high]
        while (low < high) {
            const long mid = low + (high - low) / 2;
            if (start(mid) <= index) {
                low = mid + 1;
            } else {
                high = mid;
            }
        }
        return std::max(low - 1, 0L);
    }

    // The tile: its cover, then its caption. Empty for no group.
    GridRect tileRect(long group) const {
        if (group < 0 || group >= m_groups) return GridRect{};
        const GridMetrics &m = m_in.metrics;
        return GridRect{tileX(group % m_columns), rowTop(group / m_columns) + m.minGap, m.coverSide,
                        m.coverSide + m.coverCaptionGap + m.captionHeight};
    }
    GridRect coverRect(long group) const {
        GridRect rect = tileRect(group);
        if (rect.width > 0) rect.height = m_in.metrics.coverSide;
        return rect;
    }
    GridRect captionRect(long group) const {
        GridRect rect = tileRect(group);
        if (rect.width == 0) return rect;
        const GridMetrics &m = m_in.metrics;
        rect.y += m.coverSide + m.coverCaptionGap;
        rect.height = m.captionHeight;
        return rect;
    }

    // A track's own row if its group is open (or there are no groups), else its tile row's top. 0 before the first,
    // the total height past the last, as the model's -yOffsetForRow: has it.
    double yOfIndex(long index) const {
        if (index < 0) return 0;
        if (index >= m_itemCount) return m_totalHeight;
        if (m_groups == 0) return index * m_in.metrics.rowHeight;
        const long group = groupOf(index);
        if (group == m_open) return openTracksTop() + (index - m_openStart) * m_in.metrics.rowHeight;
        return rowTop(group / m_columns);
    }

    // What the track draws in: its row across the width, or its tile's column of the tile row, the gap above the cover
    // included. The view outsets it for anything drawn outside the tile, the selection ring. Empty for no track.
    GridRect itemRectOfIndex(long index) const {
        if (index < 0 || index >= m_itemCount) return GridRect{0, yOfIndex(index), 0, 0};
        const GridMetrics &m = m_in.metrics;
        if (m_groups == 0) return GridRect{0, index * m.rowHeight, m_in.contentWidth, m.rowHeight};
        const long group = groupOf(index);
        if (group == m_open) {
            return GridRect{0, openTracksTop() + (index - m_openStart) * m.rowHeight, m_in.contentWidth, m.rowHeight};
        }
        return GridRect{tileX(group % m_columns), rowTop(group / m_columns), m.coverSide, m_tileRowHeight};
    }

    // A detected group's cover or caption, the open group's header or one of its tracks. The gap above a cover, the gap
    // between it and its caption, the gaps between tiles, an estimated tile, the open block's pad and the margins hit
    // nothing.
    GridHit hitTest(double x, double y) const {
        if (m_itemCount == 0 || !(y >= 0) || y >= m_totalHeight) return GridHit{};
        const GridMetrics &m = m_in.metrics;
        if (m_groups == 0) return trackHit(-1, std::min((long)std::floor(y / m.rowHeight), m_itemCount - 1));
        if (m_open >= 0 && y >= openBlockTop() && y < openBlockTop() + m_blockHeight) {
            const double tracksTop = openTracksTop();
            if (y < tracksTop) return GridHit{GridHit::OpenHeader, m_open, m_openStart};
            const long track = (long)std::floor((y - tracksTop) / m.rowHeight);
            if (track < m_openTracks) return trackHit(m_open, m_openStart + track);
            return GridHit{};
        }
        const long row = tileRowAt(y);
        if (row < 0 || !(x >= m.margin)) return GridHit{};
        const double inRow = y - rowTop(row) - m.minGap;
        const bool onCover = inRow >= 0 && inRow < m.coverSide;
        const bool onCaption = inRow >= m.coverSide + m.coverCaptionGap;
        if (!onCover && !onCaption) return GridHit{};
        const double column = std::floor((x - m.margin) / (m.coverSide + m_gapX));
        if (column >= m_columns) return GridHit{};
        if (x - tileX((long)column) >= m.coverSide) return GridHit{};
        const long group = row * m_columns + (long)column;
        if (group >= m_groups || !isDetected(group)) return GridHit{};
        return GridHit{GridHit::Tile, group, start(group)};
    }

    // The groups of the tile rows that cross [top, bottom), estimated ones included. The open block holds no tiles, so
    // a span inside it has none: an empty range where the next row's groups would begin.
    GridGroupRange groupsBetween(double top, double bottom) const {
        if (m_groups == 0) return GridGroupRange{};
        const long first = firstRowEndingAfter(top);
        const long last = lastRowStartingBefore(bottom);
        if (!(bottom > top) || first > last || first >= m_tileRows || last < 0) {
            const long at = std::clamp(first * m_columns, 0L, m_groups);
            return GridGroupRange{at, at};
        }
        return GridGroupRange{first * m_columns, std::min((last + 1) * m_columns, m_groups)};
    }

    // The anchor a capture takes (p6-design 2.4): the first item whose top is at or below the viewport's top, so the
    // offset is 0 or less. In a tile row that's the first track of its leftmost tile whose group isn't open; the open
    // group's tracks are items of their own. With nothing below the top, the last item, at an offset above 0.
    GridAnchor anchorAt(double top) const {
        if (m_itemCount == 0) return GridAnchor{};
        const GridMetrics &m = m_in.metrics;
        if (m_groups == 0) {
            const double row = std::ceil(std::max(top, 0.0) / m.rowHeight);
            const long index = row < (double)m_itemCount ? (long)row : m_itemCount - 1;
            return GridAnchor{index, top - index * m.rowHeight};
        }
        if (!(top > 0)) return anchorFromRow(0, top);
        const double below = std::min(top, m_gridBottom);  // past it, any row is past the last
        if (m_open >= 0 && top > rowTop(m_openRow)) {
            const double blockTop = openBlockTop();
            const double tracksTop = openTracksTop();
            // Under the open group's tile row's top, down to its block's top: the block's first track comes next.
            if (top <= blockTop) return GridAnchor{m_openStart, top - tracksTop};
            if (top < blockTop + m_blockHeight) {
                const double track = std::ceil(std::max(top - tracksTop, 0.0) / m.rowHeight);
                if (track < (double)m_openTracks) {
                    return GridAnchor{m_openStart + (long)track, top - (tracksTop + track * m.rowHeight)};
                }
                return anchorFromRow(m_openRow + 1, top);
            }
            const long row = (long)std::ceil((below - m_blockHeight) / m_tileRowHeight);
            return anchorFromRow(std::max(row, m_openRow + 1), top);
        }
        // The first row whose top is at or below the top.
        return anchorFromRow((long)std::ceil(below / m_tileRowHeight), top);
    }

    // Where a key moves the focus (p6-design 2.3). Left and Right: the previous or next group's tile. Up and Down: a
    // column's tile in the row above or below, or into the open group's tracks under their row of tiles and through
    // them a track at a time, leaving at either end (Down to the next row in the open group's column). A short last row
    // takes Down to the last tile. Page: the item a page height away in the same column (pageHeight is the visible
    // height, so it steps the tile rows in view), and at least a step. Home: the first tile. End: the last group's
    // tile, or the last track when that group is open. Open (Cmd+Down) opens the focused detected group and focuses its
    // first track; Close (Cmd+Up, Escape) closes the open group, and a focus on its tracks goes to its tile. With no
    // focus, the move starts from the first tile, as List's starts from its first row. With no groups, the rows move as
    // List's.
    GridFocus moveFocus(long index, bool onTile, GridMove move, double pageHeight = 0) const {
        const GridFocus unmoved{index, onTile, m_open, false};
        if (m_itemCount == 0) return unmoved;
        const bool noFocus = index < 0 || index >= m_itemCount;
        GridFocus target = m_groups == 0 ? flatMove(noFocus ? 0 : index, move, pageHeight)
                                         : groupedMove(noFocus ? 0 : index, noFocus || onTile, move, pageHeight);
        if (target.moved) return target;
        if (noFocus) return m_groups == 0 ? trackFocus(0) : tileFocus(0);
        return unmoved;
    }

    // D181. Between tiles, the boundary nearest the pointer across its row: before the group whose tile centre is the
    // first right of it, after the row's last tile past that. In the open block, the boundary between its tracks
    // nearest the pointer (its header: before the first; its pad: after the last). Past the last tile row: the end. A
    // boundary is real at a detected group's start, at the first estimated group after them and at the end; any other,
    // over an estimated tile, goes to the nearest real one by tiles, and the caret with it: before the detected groups
    // the first one's start, after them the first estimated group's start or the end, whichever is fewer tiles away (the
    // first on a tie). With no groups, the rows' nearest boundary.
    GridDrop dropTarget(double x, double y) const {
        const GridMetrics &m = m_in.metrics;
        if (m_itemCount == 0) return bar(0, 0);
        if (m_groups == 0) {
            const long row = toIndex(std::floor(y / m.rowHeight + 0.5), 0, m_itemCount);
            return bar(row, row * m.rowHeight);
        }
        if (m_open >= 0 && y >= openBlockTop() && y < openBlockTop() + m_blockHeight) {
            const double tracksTop = openTracksTop();
            if (y < tracksTop) return bar(m_openStart, tracksTop);
            const long track = toIndex(std::floor((y - tracksTop) / m.rowHeight + 0.5), 0, m_openTracks);
            return bar(m_openStart + track, tracksTop + track * m.rowHeight);
        }
        long boundary = m_groups;
        long row = -1;
        if (y < m_gridBottom) {
            row = y < 0 ? 0 : tileRowAt(y);
            const long first = row * m_columns;
            const long tiles = std::min(first + m_columns, m_groups) - first;
            const double firstCentre = m.margin + m.coverSide / 2;
            const long passed =
                x <= firstCentre ? 0 : toIndex(std::ceil((x - firstCentre) / (m.coverSide + m_gapX)), 0, tiles);
            boundary = first + passed;
        }
        long real = boundary;
        if (boundary < m_detectedBegin) {
            real = m_detectedBegin;
        } else if (boundary > m_detectedEnd && boundary < m_groups) {
            real = boundary - m_detectedEnd <= m_groups - boundary ? m_detectedEnd : m_groups;
        }
        if (real != boundary) row = -1;
        return caretAt(real, row);
    }

    // D175: the groups whose art the panel wants, those in [top, bottom) and overscan points each way, detected ones
    // only, as many as keep pixels^2 x 4 bytes each within maxBytes, nearest the view first and below before above.
    // What's in view is always wanted: only when it alone is over maxBytes are the wanted bytes, its own, over it.
    // openCover (album colors, whose wash the open block draws from its group's cover): the open group too, in view
    // while its block meets [top, bottom) and wanted while it meets the overscan, though its tile row may not. A range
    // is one run, so where the tile row is out of the span the run reaches up to the open group, and can take in the
    // tiles right of it in its row: at most columns - 1 covers more.
    GridArtWindow artGroupWindow(double top, double bottom, double overscan, int pixels,
                                 uint64_t maxBytes = kGridArtMaxBytes, bool openCover = false) const {
        GridArtWindow window;
        if (m_groups == 0 || !(bottom > top)) return window;
        overscan = std::max(finite(overscan), 0.0);
        window.visible = detectedPart(groupsBetween(top, bottom));
        window.wanted = detectedPart(groupsBetween(top - overscan, bottom + overscan));
        if (openCover && m_open >= 0) {
            const double blockTop = openBlockTop();
            const double blockBottom = blockTop + m_blockHeight;
            if (top < blockBottom && bottom > blockTop) window.visible = withGroup(window.visible, m_open);
            if (top - overscan < blockBottom && bottom + overscan > blockTop) {
                window.wanted = withGroup(window.wanted, m_open);
            }
        }
        const uint64_t side = (uint64_t)std::max(pixels, 1);
        const uint64_t perCover = side * side * 4;
        const long affordable = (long)std::min<uint64_t>(maxBytes / perCover, (uint64_t)m_groups);
        if (window.wanted.length() > std::max(affordable, window.visible.length())) {
            const long extra = std::max(affordable - window.visible.length(), 0L);
            const long belowRoom = window.wanted.end - window.visible.end;
            const long aboveRoom = window.visible.begin - window.wanted.begin;
            long below = std::min(belowRoom, extra - extra / 2);
            const long above = std::min(aboveRoom, extra - below);
            below = std::min(belowRoom, extra - above);
            window.wanted = GridGroupRange{window.visible.begin - above, window.visible.end + below};
        }
        window.wantedBytes = (uint64_t)window.wanted.length() * perCover;
        return window;
    }

    // D178: the points of document the detection window counts for a track. A tile row holds columns tiles of about
    // tracksPerGroup tracks each, so tile row height / (columns x tracksPerGroup); the row height with no groups. Never
    // so few that reachPoints, the points the window reaches (windowTracksAfter in PlaylistViewportSession.h), would
    // read more than maxTracks: ceil(reachPoints / this) stays at or under maxTracks.
    double pointsPerTrack(long tracksPerGroup, double reachPoints, long maxTracks) const {
        const double perTrack =
            m_groups > 0 ? m_tileRowHeight / ((double)m_columns * (double)std::max(tracksPerGroup, 1L))
                         : m_in.metrics.rowHeight;
        if (maxTracks <= 0 || !(reachPoints > 0) || !std::isfinite(reachPoints)) return perTrack;
        double least = reachPoints / (double)maxTracks;
        while (std::ceil(reachPoints / least) > (double)maxTracks) {
            least = std::nextafter(least, std::numeric_limits<double>::infinity());
        }
        return std::max(perTrack, least);
    }

    // How many group starts the queries have read since the build or the last reset: the suite's check that a query
    // reads O(1) of them, or O(log G) for a binary search.
    uint64_t startReads() const { return m_reads; }
    void resetStartReads() const { m_reads = 0; }

private:
    static double finite(double value) { return std::isfinite(value) ? value : 0; }

    // A whole number in [low, high] from a double, NaN as low.
    static long toIndex(double value, long low, long high) {
        if (!(value > (double)low)) return low;
        if (!(value < (double)high)) return high;
        return (long)value;
    }

    long start(long group) const {
        m_reads++;
        return (*m_in.groupStarts)[(size_t)group];
    }

    GridHit trackHit(long group, long index) const { return GridHit{GridHit::Track, group, index}; }

    // The first tile row whose band ends below y, or tileRows past the last.
    long firstRowEndingAfter(double y) const {
        if (!(y >= 0)) return 0;
        if (y >= m_gridBottom) return m_tileRows;
        if (m_open < 0 || y < openBlockTop()) return std::min((long)std::floor(y / m_tileRowHeight), m_tileRows);
        if (y < openBlockTop() + m_blockHeight) return m_openRow + 1;
        return std::min((long)std::floor((y - m_blockHeight) / m_tileRowHeight), m_tileRows);
    }

    // The last tile row whose band starts above y, or -1 before the first.
    long lastRowStartingBefore(double y) const {
        if (!(y > 0)) return -1;
        if (m_open < 0 || y <= openBlockTop() + m_blockHeight) {
            const long row = (long)std::ceil(std::min(y, m_gridBottom + m_tileRowHeight) / m_tileRowHeight) - 1;
            return std::min(row, m_open < 0 ? m_tileRows - 1 : m_openRow);
        }
        const long row = (long)std::ceil(std::min(y - m_blockHeight, m_tileRows * m_tileRowHeight + 1) /
                                         m_tileRowHeight) - 1;
        return std::min(row, m_tileRows - 1);
    }

    // A row's anchor: its leftmost tile whose group isn't open, else (only the open group's tile in it) the open
    // block's first track. Past the last row, the last item.
    GridAnchor anchorFromRow(long row, double top) const {
        if (row >= m_tileRows) return GridAnchor{m_itemCount - 1, top - yOfIndex(m_itemCount - 1)};
        long group = row * m_columns;
        if (group == m_open) {
            if (group + 1 < m_groups && (group + 1) / m_columns == row) {
                group++;
            } else {
                return GridAnchor{m_openStart, top - openTracksTop()};
            }
        }
        return GridAnchor{start(group), top - rowTop(row)};
    }

    // As -[PlaylistLayoutModel detectedPartOfGroupRange:]: both ends into the detected groups, so with none of them an
    // empty range at their nearest end, and an empty range among them stays where it is.
    GridGroupRange detectedPart(GridGroupRange range) const {
        return GridGroupRange{std::clamp(range.begin, m_detectedBegin, m_detectedEnd),
                              std::clamp(std::max(range.end, range.begin), m_detectedBegin, m_detectedEnd)};
    }

    // The one run that holds both the range and the group: the group alone for an empty range.
    static GridGroupRange withGroup(GridGroupRange range, long group) {
        if (range.empty()) return GridGroupRange{group, group + 1};
        return GridGroupRange{std::min(range.begin, group), std::max(range.end, group + 1)};
    }

    GridFocus tileFocus(long group, long open) const { return GridFocus{start(group), true, open, true}; }
    GridFocus tileFocus(long group) const { return tileFocus(group, m_open); }
    GridFocus trackFocus(long index) const { return GridFocus{index, false, m_open, true}; }

    GridFocus flatMove(long index, GridMove move, double pageHeight) const {
        const long page = toIndex(std::floor(finite(pageHeight) / m_in.metrics.rowHeight), 1, m_itemCount);
        long to = index;
        switch (move) {
            case GridMove::Up: to = index - 1; break;
            case GridMove::Down: to = index + 1; break;
            case GridMove::PageUp: to = index - page; break;
            case GridMove::PageDown: to = index + page; break;
            case GridMove::Home: to = 0; break;
            case GridMove::End: to = m_itemCount - 1; break;
            default: break;
        }
        to = std::clamp(to, 0L, m_itemCount - 1);
        return to == index ? GridFocus{} : trackFocus(to);
    }

    GridFocus groupedMove(long index, bool onTile, GridMove move, double pageHeight) const {
        const long group = groupOf(index);
        if (onTile || group != m_open) return tileMove(group, move, pageHeight);
        return trackMove(index, move, pageHeight);
    }

    GridFocus tileMove(long group, GridMove move, double pageHeight) const {
        const long row = group / m_columns;
        switch (move) {
            case GridMove::Left:
                return group > 0 ? tileFocus(group - 1) : GridFocus{};
            case GridMove::Right:
                return group + 1 < m_groups ? tileFocus(group + 1) : GridFocus{};
            case GridMove::Up:
                if (m_open >= 0 && row - 1 == m_openRow) return trackFocus(m_openEnd - 1);
                return row > 0 ? tileFocus(group - m_columns) : GridFocus{};
            case GridMove::Down:
                if (row == m_openRow) return trackFocus(m_openStart);
                if (group + m_columns < m_groups) return tileFocus(group + m_columns);
                return row + 1 < m_tileRows ? tileFocus(m_groups - 1) : GridFocus{};
            case GridMove::PageUp:
            case GridMove::PageDown: {
                const bool down = move == GridMove::PageDown;
                const GridFocus to = pageTarget(GridFocus{start(group), true, m_open, false}, group % m_columns,
                                                rowTop(row), down, pageHeight);
                return to.moved ? to : tileMove(group, down ? GridMove::Down : GridMove::Up, 0);
            }
            case GridMove::Home:
                return group > 0 ? tileFocus(0) : GridFocus{};
            case GridMove::End:
                return endFocus(GridFocus{start(group), true, m_open, false});
            case GridMove::Open:
                if (!isDetected(group)) return GridFocus{};
                return GridFocus{start(group), false, group, true};
            case GridMove::Close:
                return m_open >= 0 ? tileFocus(group, -1) : GridFocus{};
        }
        return GridFocus{};
    }

    GridFocus trackMove(long index, GridMove move, double pageHeight) const {
        const long column = m_open % m_columns;
        switch (move) {
            case GridMove::Left:
                return m_open > 0 ? tileFocus(m_open - 1) : GridFocus{};
            case GridMove::Right:
                return m_open + 1 < m_groups ? tileFocus(m_open + 1) : GridFocus{};
            case GridMove::Up:
                return index > m_openStart ? trackFocus(index - 1) : tileFocus(m_open);
            case GridMove::Down:
                if (index + 1 < m_openEnd) return trackFocus(index + 1);
                if (m_openRow + 1 >= m_tileRows) return GridFocus{};
                return tileFocus(std::min((m_openRow + 1) * m_columns + column, m_groups - 1));
            case GridMove::PageUp:
            case GridMove::PageDown: {
                const bool down = move == GridMove::PageDown;
                const GridFocus to = pageTarget(GridFocus{index, false, m_open, false}, column,
                                                openTracksTop() + (index - m_openStart) * m_in.metrics.rowHeight, down,
                                                pageHeight);
                return to.moved ? to : trackMove(index, down ? GridMove::Down : GridMove::Up, 0);
            }
            case GridMove::Home:
                return tileFocus(0);
            case GridMove::End:
                return endFocus(GridFocus{index, false, m_open, false});
            case GridMove::Open:
                return GridFocus{};
            case GridMove::Close:
                return tileFocus(m_open, -1);
        }
        return GridFocus{};
    }

    GridFocus endFocus(const GridFocus &from) const {
        const GridFocus to = m_open == m_groups - 1 ? trackFocus(m_itemCount - 1) : tileFocus(m_groups - 1);
        return sameFocus(to, from) ? GridFocus{} : to;
    }

    static bool sameFocus(const GridFocus &a, const GridFocus &b) {
        return a.index == b.index && a.onTile == b.onTile && a.openGroup == b.openGroup;
    }

    // The item a page height above or below the focus's top, in its column. Not moved when that's the focus itself, and
    // the caller then takes a single step.
    GridFocus pageTarget(const GridFocus &from, long column, double fromY, bool down, double pageHeight) const {
        const double step = std::max(finite(pageHeight), 0.0);
        const GridFocus to = focusAt(column, down ? fromY + step : fromY - step);
        return sameFocus(to, from) ? GridFocus{} : to;
    }

    // The item at y in a column: a tile row's tile there (or its last, in a short row), or an open track; the open
    // block's header goes to its first track and its pad to its last. Above the first row, the first; below the last,
    // the last row's tile, or the open block's last track when it comes last.
    GridFocus focusAt(long column, double y) const {
        y = std::max(y, 0.0);
        if (y >= m_gridBottom) {
            if (m_open >= 0 && m_openRow == m_tileRows - 1) return trackFocus(m_openEnd - 1);
            return tileFocus(std::min((m_tileRows - 1) * m_columns + column, m_groups - 1));
        }
        if (m_open >= 0 && y >= openBlockTop() && y < openBlockTop() + m_blockHeight) {
            const double tracks = std::floor((y - openTracksTop()) / m_in.metrics.rowHeight);
            return trackFocus(m_openStart + toIndex(tracks, 0, m_openTracks - 1));
        }
        return tileFocus(std::min(tileRowAt(y) * m_columns + column, m_groups - 1));
    }

    GridDrop bar(long row, double y) const {
        return GridDrop{row, row < m_itemCount ? row : -1, false, GridRect{0, y, m_in.contentWidth, 0}};
    }

    // The caret for the boundary before group boundary (m_groups: the end). In tile row row when the pointer is there,
    // else where the boundary is: before its tile, or after the last tile, or under the last group's tracks when that's
    // open.
    GridDrop caretAt(long boundary, long row) const {
        const GridMetrics &m = m_in.metrics;
        const long dropRow = boundary < m_groups ? start(boundary) : m_itemCount;
        if (row < 0) {
            if (boundary == m_groups && m_open == m_groups - 1) {
                return bar(m_itemCount, openTracksTop() + m_openTracks * m.rowHeight);
            }
            row = boundary < m_groups ? boundary / m_columns : (m_groups - 1) / m_columns;
        }
        const long first = row * m_columns;
        const long last = std::min(first + m_columns, m_groups) - 1;
        double x;
        if (boundary <= last) {
            const long column = boundary - first;
            x = tileX(column) - (column == 0 ? m.margin : m_gapX) / 2;
        } else {
            const long column = last - first;
            x = tileX(column) + m.coverSide + (column == m_columns - 1 ? m.margin : m_gapX) / 2;
        }
        GridDrop drop;
        drop.row = dropRow;
        drop.index = dropRow < m_itemCount ? dropRow : -1;
        drop.vertical = true;
        drop.caret = GridRect{x, rowTop(row) + m.minGap, 0, m.coverSide + m.coverCaptionGap + m.captionHeight};
        return drop;
    }

    GridInputs m_in;
    long m_itemCount = 0;
    long m_groups = 0;
    long m_detectedBegin = 0;
    long m_detectedEnd = 0;
    long m_columns = 1;
    double m_gapX = 0;
    double m_tileRowHeight = 0;
    long m_tileRows = 0;
    long m_open = -1;
    long m_openRow = -1;
    long m_openStart = -1;
    long m_openEnd = -1;
    long m_openTracks = 0;
    double m_blockHeight = 0;
    double m_gridBottom = 0;
    double m_totalHeight = 0;
    mutable uint64_t m_reads = 0;
};

}  // namespace simplaylist
