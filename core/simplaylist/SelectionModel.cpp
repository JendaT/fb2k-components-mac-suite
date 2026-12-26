//
//  SelectionModel.cpp
//  foo_simplaylist_mac
//
//  See SelectionModel.h.
//

#include "SelectionModel.h"

#include "LayoutModel.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

static IndexSet::Range setRange(IndexRange range) {
    return {(int64_t)range.begin, (int64_t)range.end};
}

void SelectionModel::selectOnly(int64_t first, int64_t last) {
    m_selected.clear();
    m_selected.add({std::min(first, last), std::max(first, last) + 1});
}

void SelectionModel::setAnchor(int64_t index) {
    m_anchor = index;
    m_anchorTrack.reset();
    m_anchorLost = false;
}

void SelectionModel::noteAnchorTrack(PressedTrackPtr track) {
    m_anchorTrack = m_anchor >= 0 ? std::move(track) : nullptr;
}

void SelectionModel::keepAnchorIfTrackIsAt(const std::function<PressedTrackPtr(int64_t)> &trackAt) {
    if (m_anchor < 0) return;
    if (m_anchorTrack) {
        const PressedTrackPtr now = trackAt(m_anchor);
        if (now && m_anchorTrack->same(*now)) return;
    }
    setAnchor(-1);
    m_anchorLost = true;
}

int64_t SelectionModel::anchorForExtend() {
    if (m_anchor < 0 && m_anchorLost && focus >= 0 && focus < m_layout.itemCount) setAnchor(focus);
    return m_anchor;
}

void SelectionModel::select(int64_t index, bool extend) {
    if (!extend || anchorForExtend() < 0) setAnchor(index);
    selectOnly(m_anchor, index);
    focus = index;
}

void SelectionModel::toggle(int64_t index) {
    if (m_selected.contains(index)) {
        m_selected.remove({index, index + 1});
    } else {
        m_selected.add({index, index + 1});
    }
}

void SelectionModel::add(IndexRange range) {
    if (range.begin < range.end) m_selected.add(setRange(range));
}

void SelectionModel::selectAll() {
    if (m_layout.itemCount > 0) m_selected.add({0, m_layout.itemCount});
}

void SelectionModel::clickGroup(IndexRange range, bool command, bool shift) {
    if (range.begin >= range.end) return;
    const IndexSet::Range group = setRange(range);

    if (command) {
        // Cmd+click on group: toggle group selection.
        if (m_selected.contains(group)) {
            m_selected.remove(group);
        } else {
            m_selected.add(group);
        }
    } else if (shift && anchorForExtend() >= 0) {
        // Shift+click: extend selection to include entire group
        selectOnly(std::min(m_anchor, group.begin), std::max(m_anchor, group.end - 1));
    } else {
        // Regular click: select all items in group
        selectOnly(group.begin, group.end - 1);
        setAnchor(group.begin);
    }
    focus = group.begin;
}

void SelectionModel::press(int64_t index, PressedTrackPtr track) {
    m_pressed = index;
    m_pressedTrack = std::move(track);
    m_clickHeld = false;
}

void SelectionModel::keepPressIfTrackIsAt(const std::function<PressedTrackPtr(int64_t)> &trackAt) {
    if (m_pressed < 0) return;
    if (m_pressedTrack) {
        const PressedTrackPtr now = trackAt(m_pressed);
        if (now && m_pressedTrack->same(*now)) return;
    }
    dropPress();
}

void SelectionModel::dropPress() {
    m_pressed = -1;
    m_pressedTrack.reset();
    m_clickHeld = false;
}

bool SelectionModel::commitHeldClick() {
    const int64_t index = m_clickHeld ? m_pressed : -1;
    m_clickHeld = false;
    if (index < 0 || index >= m_layout.itemCount) return false;
    select(index, false);
    return true;
}

int64_t SelectionModel::moveFocusBy(int64_t delta, bool extend) {
    const int64_t totalRows = m_layout.rowCount();
    if (totalRows == 0) return -1;

    // Convert current focus (playlist index) to row
    int64_t currentRow = focus >= 0 ? m_layout.rowForPlaylistIndex(focus) : 0;
    if (currentRow < 0) currentRow = 0;

    int64_t newRow = std::max<int64_t>(0, std::min(totalRows - 1, currentRow + delta));

    // Skip header/subgroup/padding rows: on in the direction of the move, then back from where it would have landed.
    int64_t index = m_layout.playlistIndexForRow(newRow);
    const int64_t onward = delta > 0 ? 1 : -1;
    for (const int64_t step : {onward, -onward}) {
        int64_t row = newRow;
        while (index < 0) {
            row += step;
            if (row < 0 || row >= totalRows) break;
            index = m_layout.playlistIndexForRow(row);
        }
        if (index >= 0) {
            newRow = row;
            break;
        }
    }
    if (index < 0) return -1;  // Couldn't find a valid track in either direction

    if (!extend) {
        setAnchor(index);
    } else if (m_anchor < 0) {
        setAnchor(focus >= 0 ? focus : index);
    }
    selectOnly(m_anchor, index);
    focus = index;
    return newRow;
}

JL_COMPONENT_END
