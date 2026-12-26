//
//  GridPaintRules.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/GridPaintRules.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr double kRingGap = 2, kRingWhole = 3, kRingPart = 1;  // the widest stays inside kGridCoverCaptionGap
constexpr double kRingReach = kRingGap + kRingWhole;
constexpr double kBadgeSide = 24, kBadgeInset = 6;
constexpr double kPointerHeight = 4, kPointerHalf = 5;
constexpr double kCaretWidth = 3;
constexpr int64_t kOverscanRows = 32;

Outline rounded(const Rect &line, double width) { return {line, coverRadius(line.w), width}; }

Rect headingOf(const GridLayout &grid) { return {0, grid.openBlockTop(), grid.contentWidth(), grid.metrics().openHeaderHeight}; }

}  // namespace

// MARK: - Tiles

Outline gridTileOutline(const Rect &cover) { return rounded(cover.inset(0.5, 0.5), 1); }

Outline gridSelectionRing(const Rect &cover, bool whole) {
    const double width = whole ? kRingWhole : kRingPart, out = kRingGap + width / 2;
    return rounded(cover.inset(-out, -out), width);
}

Outline gridFocusRing(const Rect &cover) { return rounded(cover.inset(1, 1), 2); }

GridBadge gridBadge(const Rect &cover) {
    GridBadge out;
    out.disc = {cover.x + kBadgeInset, cover.bottom() - kBadgeInset - kBadgeSide, kBadgeSide, kBadgeSide};
    // About its centre of gravity, so that it looks to be in the disc's middle.
    const double height = kBadgeSide * 0.42, width = height * 0.87;
    const Point c = out.disc.centre();
    out.triangle = {Point{c.x - width / 3, c.y - height / 2}, Point{c.x + width * 2 / 3, c.y}, Point{c.x - width / 3, c.y + height / 2}};
    return out;
}

Rect gridCover(const GridLayout &grid, int64_t group, double scale) {
    const GridRect cover = grid.coverRect(group);
    return artBox(cover.x, cover.y, grid.metrics().coverSide, scale);
}

// MARK: - A draw

Rect GridDraw::cover(int64_t group) const { return gridCover(grid_, group, scale_); }

GridGroupRange GridDraw::groups() const { return grid_.groupsBetween(dirty_.y - kRingReach, dirty_.bottom() + kRingReach); }

GridGroupRange GridDraw::albumsAhead() const {
    const double reach = grid_.tileRowHeight();
    GridGroupRange groups = grid_.groupsBetween(dirty_.y - reach, dirty_.bottom() + reach);
    const int64_t open = grid_.openGroup();
    if (open >= 0 && intersects(headingOf(grid_), dirty_)) {
        groups.begin = std::min(groups.begin, open);
        groups.end = std::max(groups.end, open + 1);
    }
    const int64_t begin = std::clamp(groups.begin, grid_.detectedBegin(), grid_.detectedEnd());
    return {begin, std::clamp(groups.end, begin, grid_.detectedEnd())};
}

std::vector<GridTile> GridDraw::tiles(const GridMarks &marks) const {
    const GridGroupRange range = groups();
    const int64_t playing = grid_.groupOf(marks.playing), echo = grid_.groupOf(marks.echo), current = grid_.groupOf(marks.currentMatch);
    std::vector<GridTile> out;
    out.reserve((size_t)std::max<int64_t>(range.length(), 0));
    for (int64_t g = range.begin; g < range.end; g++) {
        GridTile tile;
        tile.group = g;
        tile.start = grid_.groupStart(g);
        tile.cover = cover(g);
        tile.estimated = !grid_.isDetected(g);
        tile.drawsCover = intersects(tile.cover, dirty_);
        const int64_t end = grid_.groupEnd(g);
        if (marks.selected.intersects({tile.start, end})) {
            const Outline ring = gridSelectionRing(tile.cover, marks.selected.contains({tile.start, end}));
            if (intersects(ring.line.inset(-ring.width / 2, -ring.width / 2), dirty_)) tile.selection = ring;
        }
        if (tile.drawsCover && end > tile.start && marks.anyMatch && marks.anyMatch({(size_t)tile.start, (size_t)end})) {
            tile.currentMatch = g == current;
            tile.match = findRing(tile.cover, tile.currentMatch);
        }
        if (!tile.estimated) {
            using Badge = GridTile::Badge;
            if (tile.drawsCover) tile.badge = g == playing ? Badge::Playing : g == echo ? Badge::Echo : Badge::None;
            const Rect caption = jlRect(grid_.captionRect(g));
            if (intersects(caption, dirty_)) tile.caption = caption;
        }
        out.push_back(tile);
    }
    return out;
}

std::optional<GridBlock> GridDraw::block() const {
    const int64_t open = grid_.openGroup();
    GridBlock out;
    out.box = {0, grid_.openBlockTop(), grid_.contentWidth(), grid_.openBlockHeight()};
    if (open < 0 || !intersects(out.box, dirty_)) return {};
    out.group = open;
    out.start = grid_.groupStart(open);
    out.fill = intersection(out.box, dirty_);
    if (dirty_.y < out.box.y + kPointerHeight) {
        const double x = jlRect(grid_.coverRect(open)).centre().x, y = out.box.y;
        out.pointer = {Point{x - kPointerHalf, y + kPointerHeight}, Point{x, y}, Point{x + kPointerHalf, y + kPointerHeight}};
    }
    if (intersects(headingOf(grid_), dirty_)) out.heading = headingOf(grid_);

    const double top = grid_.openTracksTop(), rowHeight = grid_.metrics().rowHeight;
    const int64_t count = grid_.groupEnd(open) - out.start;
    const double from = std::max(dirty_.y, top), to = std::min(dirty_.bottom(), top + (double)count * rowHeight);
    if (count > 0 && to > from) {
        out.tracks.first = out.start + std::clamp<int64_t>((int64_t)std::floor((from - top) / rowHeight), 0, count - 1);
        out.tracks.last = out.start + std::clamp<int64_t>((int64_t)std::ceil((to - top) / rowHeight) - 1, 0, count - 1);
        out.ahead = {std::max(out.start, out.tracks.first - kOverscanRows),
                     std::min(out.start + count - 1, out.tracks.last + kOverscanRows)};
    }
    return out;
}

GridDraw::Focus GridDraw::focus(int64_t index, bool onTile) const {
    Focus out;
    if (index < 0 || index >= grid_.itemCount()) return out;
    if (!onTile) {
        const Rect row = jlRect(grid_.itemRectOfIndex(index));
        if (intersects(row, dirty_)) out.row = row;
        return out;
    }
    const int64_t group = grid_.groupOf(index);
    const GridGroupRange range = groups();
    if (group >= range.begin && group < range.end) out.tile = gridFocusRing(cover(group));
    return out;
}

Rect gridCaret(const GridDrop &drop, double scale) {
    if (!drop.vertical) return {drop.caret.x, drop.caret.y - 1, drop.caret.width, kCaretWidth};
    return {snap(drop.caret.x - kCaretWidth / 2, scale), drop.caret.y, kCaretWidth, drop.caret.height};
}

// MARK: - Asking for covers and redrawing them

std::optional<GridArtWindow> gridArtWanted(const GridLayout &grid, const Rect &visible, int pixels, bool albumColors) {
    if (grid.groupCount() == 0) return GridArtWindow{};
    if (visible.empty()) return {};
    return grid.artGroupWindow(visible.y, visible.bottom(), visible.h * kGridArtOverscanScreens, pixels, kGridArtMaxBytes, albumColors);
}

static Rect outwardToPixels(const Rect &r, double scale) {
    const double x = snapDown(r.x, scale), y = snapDown(r.y, scale);
    return {x, y, snapUp(r.right(), scale) - x, snapUp(r.bottom(), scale) - y};
}

Rect gridArtRedraw(const GridLayout &grid, const Rect &visible, double scale) {
    return grid.groupCount() == 0 ? Rect{} : outwardToPixels(visible, scale);
}

std::vector<Rect> gridArtOutside(const GridLayout &grid, const Rect &visible, Size view, double scale) {
    std::vector<Rect> out;
    if (grid.groupCount() == 0) return out;
    const Rect seen = outwardToPixels(visible, scale);
    if (seen.y > 0) out.push_back({0, 0, view.w, seen.y});
    if (seen.bottom() < view.h) out.push_back({0, seen.bottom(), view.w, view.h - seen.bottom()});
    return out;
}

RowSpan gridTracksBetween(const GridLayout &grid, double top, double bottom) {
    RowSpan out{grid.itemCount(), -1};
    const GridGroupRange tiles = grid.groupsBetween(top, bottom);
    if (!tiles.empty()) out = {grid.groupStart(tiles.begin), grid.groupEnd(tiles.end - 1) - 1};
    if (const int64_t open = grid.openGroup(); open >= 0) {
        const double rowHeight = grid.metrics().rowHeight, tracksTop = grid.openTracksTop();
        const int64_t start = grid.groupStart(open), count = grid.groupEnd(open) - start;
        const auto row = [&](double y) { return start + std::clamp<int64_t>((int64_t)std::floor((y - tracksTop) / rowHeight), 0, count - 1); };
        if (count > 0 && bottom >= tracksTop && top < tracksTop + (double)count * rowHeight) {
            out = {std::min(out.first, row(top)), std::max(out.last, row(bottom))};
        }
    }
    if (out.last < out.first) out.first = out.last = std::clamp<int64_t>(grid.anchorAt(top).index, 0, grid.itemCount() - 1);
    return out;
}

JL_COMPONENT_END
