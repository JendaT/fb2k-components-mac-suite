//
//  ListInput.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/ListInput.h"

#include "simplaylist/SourceWalk.h"

#include <algorithm>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr double kDragDistance = 5;
constexpr double kNarrowestColumn = 40, kWidestColumn = 300;  // the header bar's limits for the group column
constexpr double kPerPoint = 0.5, kPerLine = 10;              // of the wheel, to the column's width

char letterOf(const KeyInput &input) {
    if (input.key != Key::Character || input.text.empty()) return 0;
    const char c = input.text.front();
    return c >= 'A' && c <= 'Z' ? (char)(c - 'A' + 'a') : c;
}

void changed(SelectionHost &host) {
    host.selectionChanged();
    host.redraw();
}

// The tracks a press on the row takes, on a heading and in the group column. None for a track's own and for an estimated
// group, which has none to take.
std::optional<IndexRange> groupPressed(const ListHost &host, int64_t row, Point at) {
    const LayoutModel &rows = host.rows();
    if (!rows.isRowGroupHeader(row) && !inGroupColumn(host, at)) return {};
    const int64_t group = rows.groupIndexForRow(row);
    if (!rows.isGroupDetected(group)) return {};
    const std::optional<IndexRange> tracks = rows.playlistIndexRangeForGroup(group);
    return tracks && tracks->begin < tracks->end ? tracks : std::nullopt;
}

}  // namespace

bool isDragDistance(Point moved) { return moved.x * moved.x + moved.y * moved.y >= kDragDistance * kDragDistance; }

bool inGroupColumn(const ListHost &host, Point at) {
    return at.x < host.groupColumn() && host.groupColumn() > 0 && !host.rows().groupStarts().empty();
}

int64_t clickedIndex(const ListHost &host, Point at) {
    const LayoutModel &rows = host.rows();
    const int64_t row = host.rowAt(at);
    if (row < 0) return -1;
    if (!inGroupColumn(host, at) && !rows.isRowGroupHeader(row) && !rows.isRowSubgroupHeader(row)) return rows.playlistIndexForRow(row);
    const int64_t group = rows.groupIndexForRow(row);
    if (!rows.isGroupDetected(group)) return -1;
    const std::optional<IndexRange> tracks = rows.playlistIndexRangeForGroup(group);
    return tracks && tracks->begin < tracks->end ? (int64_t)tracks->begin : -1;
}

std::optional<int64_t> notePressed(const ListHost &host, Point at) {
    const int64_t note = host.rows().noteIndexForRow(host.rowAt(at));
    if (note < 0) return {};
    if (!inGroupColumn(host, at)) return note;
    return host.rows().isNoteInsideGroup(note) ? std::nullopt : std::optional(kBetweenAlbums);
}

void selectIndex(SelectionHost &host, int64_t index, bool extend) {
    host.changeSelection([&](SelectionModel &selection) { selection.select(index, extend); });
    changed(host);
}

void moveFocus(ListHost &host, int64_t rows, bool extend) {
    int64_t row = -1;
    host.changeSelection([&](SelectionModel &selection) { row = selection.moveFocusBy(rows, extend); });
    if (row < 0) return;
    if (row < host.rows().rowCount()) host.reveal(host.rowBox(row));
    changed(host);
}

void selectAll(SelectionHost &host) {
    if (host.rows().itemCount == 0) return;
    host.changeSelection([](SelectionModel &selection) { selection.selectAll(); });
    changed(host);
}

// MARK: - The mouse

void ListInput::press(ListHost &host, const PointerInput &input) {
    host.changeSelection([](SelectionModel &selection) { selection.dropPress(); });
    const int64_t row = host.rowAt(input.at);
    if (row < 0) {
        host.changeSelection([](SelectionModel &selection) { selection.deselectAll(); });
        changed(host);
        return;
    }
    // In the group column too: what a double click plays when this is its second press, by the track and not the row.
    const int64_t index = host.rows().playlistIndexForRow(row);
    if (index >= 0) {
        PressedTrackPtr track = host.trackAt(index);
        host.changeSelection([&](SelectionModel &selection) { selection.press(index, std::move(track)); });
    }

    const bool command = (input.modifiers & ModPrimary) != 0, shift = (input.modifiers & ModShift) != 0;
    if (const std::optional<IndexRange> tracks = groupPressed(host, row, input.at)) {
        host.changeSelection([&](SelectionModel &selection) { selection.clickGroup(*tracks, command, shift); });
        changed(host);
        return;
    }
    if (index < 0) return;
    if (command) {
        host.changeSelection([&](SelectionModel &selection) { selection.toggle(index); });
        changed(host);
        host.changeSelection([&](SelectionModel &selection) { selection.focus = index; });
        return;
    }
    const SelectionModel &now = host.selection();
    if (shift && now.focus >= 0) return selectIndex(host, index, true);
    // One of several: a drag may take them all, so the release decides.
    if (now.selected().contains(index) && now.selected().count() > 1) {
        host.changeSelection([](SelectionModel &selection) { selection.holdClickOnPress(); });
        return;
    }
    selectIndex(host, index, false);
}

void ListInput::menuPress(ListHost &host, Point at) {
    const int64_t row = host.rowAt(at);
    const int64_t index = row >= 0 ? host.rows().playlistIndexForRow(row) : -1;
    if (index >= 0 && !host.selection().selected().contains(index)) selectIndex(host, index, false);
}

bool ListInput::dragBegins(ListHost &host) {
    host.changeSelection([](SelectionModel &selection) { selection.dropHeldClick(); });
    return !host.selection().selected().empty();
}

void ListInput::release(ListHost &host, int clicks) {
    bool selects = false;
    host.changeSelection([&](SelectionModel &selection) { selects = selection.commitHeldClick(); });
    if (selects) changed(host);
    // The track of the second press, not the one under the mouse: a change with the button down may have moved the rows.
    const int64_t pressed = host.selection().pressed();
    if (clicks == 2 && pressed >= 0 && host.rows().rowForPlaylistIndex(pressed) >= 0) host.activate(pressed);
    host.changeSelection([](SelectionModel &selection) { selection.dropPress(); });
}

bool ListInput::wheel(ListHost &host, WheelPhase phase, const WheelInput &input) {
    const double width = host.groupColumn();
    if (!m_route.resizes(phase, input.momentum, (input.modifiers & m_keys.resizeColumn) != 0 && width > 0)) return false;
    const double wanted = std::clamp(width - input.dy * (input.precise ? kPerPoint : kPerLine), kNarrowestColumn, kWidestColumn);
    if (wanted != width) {
        host.resizeGroupColumn(wanted);
        host.redraw();
    }
    return true;
}

// MARK: - The keys

std::optional<ListCommand> ListInput::command(const KeyInput &input) const {
    for (const ListKeys::Command &each : m_keys.commands) {
        if (input.modifiers == each.modifiers && input.key == each.key && letterOf(input) == each.letter) return each.does;
    }
    return {};
}

bool ListInput::key(ListHost &host, const KeyInput &input) const {
    const unsigned held = input.modifiers & (ModShift | ModPrimary | ModAlt | ModMacControl);
    const bool shift = (held & ModShift) != 0;
    const int64_t focus = host.selection().focus;
    const auto page = [&] { return (int64_t)(host.visibleHeight() / host.rows().rowHeight); };
    switch (input.key) {
        case Key::Up:
            if (host.style() != kDisplayStyleGrid && upGoesToField({.held = input.repeat, .modified = held != 0}, focus) && host.upToField()) {
                return true;
            }
            moveFocus(host, -1, shift);
            return true;
        case Key::Down: moveFocus(host, 1, shift); return true;
        case Key::PageUp: moveFocus(host, -page(), shift); return true;
        case Key::PageDown: moveFocus(host, page(), shift); return true;
        // Past the end, from where the nearest track is found. In rows, not tracks: headings are among them.
        case Key::Home: moveFocus(host, -host.rows().rowCount(), shift); return true;
        case Key::End: moveFocus(host, host.rows().rowCount(), shift); return true;
        case Key::Left: return held == 0 && host.showSource(-1);
        case Key::Right: return held == 0 && host.showSource(1);
        case Key::Space:
            if (!input.repeat) host.playPause();  // held, it would go back and forth
            return true;
        case Key::Return:
            if (input.repeat) return true;        // held, it would start the track again
            if (held == m_keys.showInBrowser && host.showInBrowser(focus)) return true;
            if (focus >= 0 && host.rows().rowForPlaylistIndex(focus) >= 0) host.activate(focus);
            return true;
        case Key::Backspace:
        case Key::Delete:
            if (host.takesDelete(input)) return true;
            if (input.key == Key::Backspace && !m_keys.backspaceRemoves) return false;
            host.removeSelected();
            return true;
        default: break;
    }
    const bool command = (held & ModPrimary) != 0;
    if (command && letterOf(input) == 'a') {
        selectAll(host);
        return true;
    }
    if (!command && letterOf(input) == 'q') {
        if (!input.repeat && !host.selection().selected().empty()) host.queueSelected();
        return true;
    }
    return false;
}

JL_COMPONENT_END
