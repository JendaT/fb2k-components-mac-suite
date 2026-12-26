//
//  GridViewModel.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/GridViewModel.h"

#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/ListInput.h"
#include "simplaylist/PlaylistViewportSession.h"

#include <algorithm>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

IndexRange tracksOf(const GridLayout &grid, int64_t group) {
    const int64_t start = grid.groupStart(group);
    return {(size_t)start, (size_t)std::max(grid.groupEnd(group), start)};
}

IndexSet::Range indices(IndexRange range) { return {(int64_t)range.begin, (int64_t)range.end}; }

// The tile and the gap over it, for the open album too, whose tracks have rows of their own.
Rect tileItem(const GridLayout &grid, int64_t group) {
    const GridRect tile = grid.tileRect(group);
    return {tile.x, grid.rowTop(group / grid.columns()), tile.width, grid.tileRowHeight()};
}

// Asks for the track only to compare it with one: at quit the owner has let go of its own, and mustn't take one again.
bool stillAt(const GridHost &host, int64_t index, const PressedTrackPtr &before) {
    if (!before) return false;
    const PressedTrackPtr now = host.trackAt(index);
    return now && before->same(*now);
}

// An estimated album's tile, which hitTest doesn't know.
bool onEstimatedTile(const GridLayout &grid, Point at) {
    const int64_t row = grid.tileRowAt(at.y), columns = grid.columns();
    if (row < 0) return false;
    for (int64_t g = row * columns; g < std::min((row + 1) * columns, grid.groupCount()); g++) {
        if (!grid.isDetected(g) && jlRect(grid.tileRect(g)).contains(at)) return true;
    }
    return false;
}

std::optional<GridMove> moveFor(const KeyInput &input) {
    const bool command = (input.modifiers & ModPrimary) != 0;
    switch (input.key) {
        case Key::Left: return GridMove::Left;
        case Key::Right: return GridMove::Right;
        case Key::Up: return command ? GridMove::Close : GridMove::Up;
        case Key::Down: return command ? GridMove::Open : GridMove::Down;
        case Key::PageUp: return GridMove::PageUp;
        case Key::PageDown: return GridMove::PageDown;
        case Key::Home: return GridMove::Home;
        case Key::End: return GridMove::End;
        case Key::Escape: return GridMove::Close;
        default: return {};
    }
}

}  // namespace

double gridCaptionLine(double measured) { return std::ceil(measured); }

GridMetrics gridMetrics(int64_t tileSize, double rowHeight, double captionLine) {
    return {.coverSide = gridCoverSide(tileSize),
            .captionHeight = gridCaptionHeight(captionLine),
            .coverCaptionGap = kGridCoverCaptionGap,
            .minGap = kGridMinGap,
            .margin = kGridMargin,
            .rowHeight = rowHeight,
            .openHeaderHeight = gridOpenHeaderHeight(rowHeight),
            .openPad = kGridOpenPad};
}

double gridPointsPerTrack(double width, const GridMetrics &metrics, double viewportHeight, double screenHeight) {
    // As far as the window reaches below its target: windowTracksAfter.
    const double reach = std::max({viewportHeight * 2, screenHeight, kWindowFloorPoints});
    GridInputs inputs;
    inputs.itemCount = 1;
    inputs.groupStarts = std::make_shared<const std::vector<int64_t>>(1, 0);
    inputs.detectedEnd = 1;
    inputs.contentWidth = width;
    inputs.metrics = metrics;
    return GridLayout(std::move(inputs)).pointsPerTrack(kGridWindowTracksPerGroup, reach, kGridWindowMaxTracks);
}

// MARK: - The layout

const GridLayout &GridViewModel::layout(const GridHost &host) {
    const BuiltFrom from{host.generation(), host.width(), host.metrics(), m_openStart};
    if (m_layout && m_builtFrom == from) return *m_layout;
    const LayoutModel &rows = host.rows();
    const size_t groups = rows.groupStarts().size();
    GridInputs inputs;
    inputs.itemCount = rows.itemCount;
    inputs.groupStarts = rows.groupStarts().shared();
    inputs.detectedBegin = (int64_t)std::min(rows.detectedGroups.begin, groups);
    inputs.detectedEnd = (int64_t)std::min(rows.detectedGroups.end, groups);
    inputs.contentWidth = from.width;
    inputs.metrics = from.metrics;
    inputs.openGroup = groupStartingAt(host, m_openStart);
    m_layout.emplace(std::move(inputs));
    m_builtFrom = from;
    return *m_layout;
}

int64_t GridViewModel::groupStartingAt(const GridHost &host, int64_t start) const {
    if (start < 0) return -1;
    const SharedList<int64_t> &starts = host.rows().groupStarts();
    const auto found = std::lower_bound(starts.begin(), starts.end(), start);
    return found != starts.end() && *found == start ? (int64_t)(found - starts.begin()) : -1;
}

// MARK: - The viewport

bool GridViewModel::hintHolds(const GridLayout &grid, double top) const {
    return m_hint && m_hint->anchor.index >= 0 && m_hint->anchor.index < grid.itemCount() && m_hint->top == top &&
           m_hint->width == grid.contentWidth() && m_hint->openGroup == grid.openGroup() &&
           grid.yOfIndex(m_hint->anchor.index) == m_hint->itemTop;
}

std::optional<GridAnchor> GridViewModel::anchor(const GridHost &host) {
    const auto viewport = host.viewport();
    if (!viewport || viewport->height <= 0 || host.rows().itemCount == 0) return {};
    const GridLayout &grid = layout(host);
    const GridAnchor anchor = hintHolds(grid, viewport->top) ? m_hint->anchor : grid.anchorAt(viewport->top);
    return anchor.index < 0 ? std::nullopt : std::optional(anchor);
}

void GridViewModel::anchorApplied(const GridHost &host, int64_t index, double offset) {
    const auto viewport = host.viewport();
    if (!viewport) return;
    const GridLayout &grid = layout(host);
    m_hint = Hint{{index, offset}, viewport->top, grid.contentWidth(), grid.yOfIndex(index), grid.openGroup(), host.trackAt(index)};
}

void GridViewModel::widthWillChange(const GridHost &host) {
    if (++m_widthDepth != 1) return;
    m_widthAnchor.reset();
    const auto viewport = host.viewport();
    // As built for the width before: the host has the new one already.
    if (!viewport || !m_layout || m_builtFrom.generation != host.generation() || m_layout->itemCount() == 0) return;
    const bool fromHint = hintHolds(*m_layout, viewport->top);
    const GridAnchor anchor = fromHint ? m_hint->anchor : m_layout->anchorAt(viewport->top);
    if (anchor.index >= 0) m_widthAnchor = WidthAnchor{anchor, m_layout->columns(), fromHint};
}

void GridViewModel::widthChanged(GridHost &host) {
    if (m_widthDepth <= 0) return;
    if (m_widthDepth == 1 && m_widthAnchor) {
        const WidthAnchor before = *m_widthAnchor;
        const GridLayout &grid = layout(host);
        if (grid.columns() != before.columns) {
            // The tiles have moved to other rows: the item goes back to where it was on screen, if it is still there.
            if (before.anchor.index < grid.itemCount()) {
                host.scrollTo(grid.yOfIndex(before.anchor.index) + before.anchor.offset);
                anchorApplied(host, before.anchor.index, before.anchor.offset);
            }
        } else if (before.fromHint && m_hint) {
            m_hint->width = grid.contentWidth();  // only the gaps across are others
        }
    }
    if (--m_widthDepth == 0) m_widthAnchor.reset();
}

// MARK: - Changes of the playlist

void GridViewModel::rowsChanged(const GridHost &host) {
    if (m_openStart < 0) return;
    const int64_t group = groupStartingAt(host, m_openStart);
    // Another track at that number: the album has moved or gone, and the one there now mustn't open in its place.
    if (group >= 0 && host.rows().isGroupDetected(group) && stillAt(host, m_openStart, m_openTrack)) return;
    m_openStart = -1;
    m_openTrack.reset();
}

void GridViewModel::tracksMayHaveChanged(const GridHost &host) {
    if (host.selection().pressed() < 0) m_pressedTile = -1;
    m_toggledTile = -1;
    if (m_hint && !stillAt(host, m_hint->anchor.index, m_hint->track)) m_hint.reset();
}

void GridViewModel::otherPlaylist() {
    m_openStart = m_pressedTile = m_toggledTile = -1;
    m_openTrack.reset();
}

void GridViewModel::letGoOfTracks() {
    m_pressedTile = m_toggledTile = -1;
    m_hint.reset();
    m_openTrack.reset();
}

// MARK: - The open album

bool GridViewModel::focusOnTile(const GridLayout &grid, int64_t focus) const {
    const int64_t open = grid.openGroup();
    if (open < 0 || focus < 0 || focus >= grid.itemCount() || grid.groupOf(focus) != open) return true;
    return focus == grid.groupStart(open) && m_focusOnTile;
}

void GridViewModel::toggle(GridHost &host, int64_t group) {
    open(host, layout(host).openGroup() == group ? -1 : group, group);
}

// -1 closes. keptGroup's row of tiles stays where it is on screen, but for a document that has got too short, and for a
// block that would end below the view: that scrolls down as far as it takes, and no further than keptGroup's row at the top.
void GridViewModel::open(GridHost &host, int64_t group, int64_t keptGroup) {
    const GridLayout &before = layout(host);
    const int64_t start = group >= 0 ? before.groupStart(group) : -1;
    if (start == m_openStart && before.openGroup() == group) return;
    const auto viewport = host.viewport();
    const double top = viewport ? viewport->top : 0;
    const bool keeps = viewport && keptGroup >= 0 && keptGroup < before.groupCount();
    const double keptY = keeps ? before.rowTop(keptGroup / before.columns()) - top : 0;
    const bool hintHeld = viewport && hintHolds(before, top);

    m_openStart = start;
    m_openTrack = start >= 0 ? host.trackAt(start) : nullptr;
    host.resizeDocument();
    const GridLayout &after = layout(host);
    if (keeps) {
        const double rowTop = after.rowTop(keptGroup / after.columns());
        double wanted = rowTop - keptY;
        if (after.openGroup() >= 0) {
            const double blockEnd = after.openBlockTop() + after.openBlockHeight();
            if (blockEnd > wanted + viewport->height) wanted = std::max(wanted, std::min(blockEnd - viewport->height, rowTop));
        }
        host.scrollTo(wanted);
    }
    // An album that opens beside the anchor's changes nothing about where the viewport is.
    if (hintHeld && m_hint && host.viewport()->top == m_hint->top && after.yOfIndex(m_hint->anchor.index) == m_hint->itemTop) {
        m_hint->openGroup = after.openGroup();
    }
    host.redraw();
}

// MARK: - Input

void GridViewModel::selectGroup(GridHost &host, IndexRange tracks, bool command, bool shift) {
    host.changeSelection([&](SelectionModel &selection) { selection.clickGroup(tracks, command, shift); });
}

// A click on a tile selects its album as List's heading does and, a plain one, opens or closes it as the button comes up. A
// double click plays the album from its first track and leaves it open.
bool GridViewModel::press(GridHost &host, const PointerInput &input) {
    const int64_t toggled = std::exchange(m_toggledTile, -1);
    m_pressedTile = -1;
    m_pressKeptSelection = false;
    if (input.secondary) return false;
    const GridLayout &grid = layout(host);
    if (grid.groupCount() == 0) return false;

    GridHit hit = grid.hitTest(input.at.x, input.at.y);
    const int64_t second = input.clicks == 2 ? groupStartingAt(host, toggled) : -1;
    if (second >= 0 && grid.isDetected(second)) hit = {GridHit::Tile, second, grid.groupStart(second)};
    if (hit.kind == GridHit::Track) {
        m_focusOnTile = false;
        return false;
    }
    const bool estimated = hit.kind == GridHit::None && onEstimatedTile(grid, input.at);
    if (hit.kind == GridHit::None && !estimated) return false;

    host.takesPress();
    host.changeSelection([](SelectionModel &selection) { selection.dropPress(); });
    if (estimated) return true;  // selects nothing

    const bool command = (input.modifiers & ModPrimary) != 0, shift = (input.modifiers & ModShift) != 0;
    const bool tile = hit.kind == GridHit::Tile;
    const IndexRange tracks = tracksOf(grid, hit.group);
    if (tile) {
        PressedTrackPtr track = host.trackAt(hit.index);
        host.changeSelection([&](SelectionModel &selection) { selection.press(hit.index, std::move(track)); });
        if (!command && !shift && input.clicks == 1) m_pressedTile = hit.index;
    }
    // An album that is only a part of the selection: a drag may take all of it, so the release decides.
    const IndexSet &selected = host.selection().selected();
    if (m_pressedTile >= 0 && selected.count() > (int64_t)(tracks.end - tracks.begin) && selected.contains(indices(tracks))) {
        m_pressKeptSelection = true;
        return true;
    }
    selectGroup(host, tracks, command, shift);
    if (tile && input.clicks == 2 && !command && !shift && grid.openGroup() != hit.group) open(host, hit.group, hit.group);
    m_focusOnTile = tile;
    host.selectionChanged();
    host.redraw();
    return true;
}

void GridViewModel::release(GridHost &host, int clicks, Point moved, bool dragging) {
    const int64_t start = std::exchange(m_pressedTile, -1);
    const bool keptSelection = std::exchange(m_pressKeptSelection, false);
    if (start < 0 || clicks != 1 || dragging) return;
    if (isDragDistance(moved)) return;
    const GridLayout &grid = layout(host);
    const int64_t group = groupStartingAt(host, start);  // the rows may have changed with the button down
    if (group < 0 || !grid.isDetected(group)) return;
    if (keptSelection) {
        selectGroup(host, tracksOf(grid, group), false, false);
        m_focusOnTile = true;
        host.selectionChanged();
        host.redraw();
    }
    toggle(host, group);
    m_toggledTile = start;
}

std::optional<int64_t> GridViewModel::menuPress(GridHost &host, Point at) {
    const GridLayout &grid = layout(host);
    if (grid.groupCount() == 0) return {};
    const GridHit hit = grid.hitTest(at.x, at.y);
    if (hit.kind != GridHit::Tile) return {};
    const IndexRange tracks = tracksOf(grid, hit.group);
    if (!host.selection().selected().contains(indices(tracks))) {
        selectGroup(host, tracks, false, false);
        m_focusOnTile = true;
        host.selectionChanged();
        host.redraw();
    }
    return hit.index;
}

// The arrows, pages and ends move between tiles and through the open album's tracks, and select where they come to. The
// primary modifier with Down opens the album, with Up closes it, as Escape does, and leaves the selection.
bool GridViewModel::key(GridHost &host, const KeyInput &input) {
    const std::optional<GridMove> move = moveFor(input);
    if (!move) return false;
    const GridLayout &before = layout(host);
    if (before.groupCount() == 0) return false;
    if (*move == GridMove::Close && before.openGroup() < 0) return true;
    const int64_t focus = host.selection().focus;
    const GridFocus to = before.moveFocus(focus, focusOnTile(before, focus), *move, host.viewport().value_or(GridHost::Viewport{}).height);
    if (!to.moved) return true;

    if (to.openGroup != before.openGroup()) open(host, to.openGroup, before.groupOf(to.index));
    const GridLayout &grid = layout(host);
    const int64_t group = grid.groupOf(to.index);
    const bool shift = (input.modifiers & ModShift) != 0;
    host.changeSelection([&](SelectionModel &selection) {
        // Only a move to a tile asks for the anchor here: asking makes the focus the anchor if an edit took it.
        const bool toggles = *move == GridMove::Open || *move == GridMove::Close;
        const int64_t anchor = shift && to.onTile && !toggles ? selection.anchorForExtend() : -1;
        // An estimated tile takes the focus alone, as a click selects nothing there.
        if (toggles || (to.onTile && !grid.isDetected(group))) {
            selection.focus = to.index;
        } else if (!to.onTile) {
            selection.select(to.index, shift);
        } else if (anchor >= 0 && anchor < grid.itemCount()) {
            // Whole albums from the anchor's, which stays. From an estimated one, from the nearest that is detected.
            const int64_t from = std::clamp(grid.groupOf(anchor), grid.detectedBegin(), grid.detectedEnd() - 1);
            selection.deselectAll();
            selection.add({(size_t)grid.groupStart(std::min(from, group)), (size_t)grid.groupEnd(std::max(from, group))});
            selection.focus = to.index;
        } else {
            selection.clickGroup(tracksOf(grid, group), false, false);
        }
    });
    m_focusOnTile = to.onTile;
    host.reveal(to.onTile ? tileItem(grid, group) : jlRect(grid.itemRectOfIndex(to.index)));
    host.selectionChanged();
    host.redraw();
    return true;
}

// MARK: - A drag over the view

int64_t GridViewModel::drag(GridHost &host, Point at, double scale, bool shown) {
    const GridDrop drop = layout(host).dropTarget(at.x, at.y);
    const Rect caret = gridCaret(drop, scale);
    // One row can have two places: after a row's last tile, and before the next one's first. The rows' redraws don't tell.
    if (shown && caret != m_caret) {
        if (!m_caret.empty()) host.redraw(caretArea());
        host.redraw(caret.inset(-1, -1));
    }
    m_caret = caret;
    return drop.row;
}

Rect GridViewModel::caretArea() const { return m_caret.empty() ? Rect{} : m_caret.inset(-1, -1); }

JL_COMPONENT_END
