//
//  LayoutModelCode.h
//  foo_simplaylist_mac
//
//  LayoutModel's functions, for LayoutModel.cpp alone, and for RowMappingBudgetTests.cpp, which compiles them with a probe
//  that counts. Keeps row placement, hit testing and drop positions in the same coordinate system.
//

#pragma once

#include "LayoutModel.h"

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

// Called at each read of an input list or a row cache in a query.
#ifndef JL_LAYOUT_PROBE
#define JL_LAYOUT_PROBE() ((void)0)
#endif

namespace {

template <class List>
int64_t read(const List &list, int64_t i) {
    JL_LAYOUT_PROBE();
    return list[(size_t)i];
}

// In list[begin, end), which rises, the first index whose value is at or past value: end if none is.
template <class List>
size_t firstAtOrAfter(const List &list, IndexRange within, int64_t value) {
    size_t low = within.begin;
    size_t high = within.end;
    while (low < high) {
        const size_t middle = low + (high - low) / 2;
        if (read(list, (int64_t)middle) < value) low = middle + 1;
        else high = middle;
    }
    return low;
}

// Inset keeps one logical padding row at the end of each List group,
// including estimated groups. Only its height changes.
double paddingDelta(double inset, double rowHeight) {
    return inset > 0 ? inset - rowHeight : 0;
}

}  // namespace

// Every input baseRowForGroupHeader reads drops the header rows.
void LayoutModel::setGroupStarts(SharedList<int64_t> starts) {
    m_groupStarts = std::move(starts);
    m_groupHeaderRowsValid = false;
}

void LayoutModel::setSubgroupStarts(SharedList<int64_t> starts) {
    m_subgroupStarts = std::move(starts);
    m_groupHeaderRowsValid = false;
}

void LayoutModel::setGroupPaddingRows(SharedList<int64_t> padding) {
    m_groupPaddingRows = std::move(padding);
    m_groupHeaderRowsValid = false;
}

void LayoutModel::setAlbumInset(double inset) {
    m_albumInset = inset;
    m_groupHeaderRowsValid = false;
}

void LayoutModel::setHeaderDisplayStyle(int64_t style) {
    m_headerDisplayStyle = style;
    m_groupHeaderRowsValid = false;
}

void LayoutModel::setLayout(const DisplayLayout &layout) {
    itemCount = (int64_t)layout.itemCount;
    setGroupStarts(layout.groupStarts);
    setGroupPaddingRows(layout.groupPaddingRows);
    setSubgroupStarts(layout.subgroupStarts);
    subgroupHeaders = layout.subgroupHeaders;
    subgroupCountPerGroup = layout.subgroupCountPerGroup;
    detectedGroups = layout.detectedGroups;
}

// One linear pass, O(groups + subgroups), replacing a binary search per group.
//
// Both lists of starts strictly increase (a documented precondition), so a single advancing cursor over the subgroups yields
// exactly what subgroupCountBeforePlaylistIndex would compute for each group start.
void LayoutModel::rebuildGroupHeaderRows() const {
    const int64_t groups = groupCount();
    m_groupHeaderRows.assign((size_t)groups, 0);
    const bool hasHeader = hasHeaderRow();
    size_t subgroupsBefore = 0;
    for (int64_t g = 0; g < groups; g++) {
        const int64_t start = m_groupStarts[(size_t)g];
        while (subgroupsBefore < m_subgroupStarts.size() && m_subgroupStarts[subgroupsBefore] < start) subgroupsBefore++;
        m_groupHeaderRows[(size_t)g] =
            start + (int64_t)subgroupsBefore + cumulativePaddingBeforeGroup(g) + (hasHeader ? g : 0);
    }
    m_groupHeaderRowsValid = true;
}

void LayoutModel::rebuildPaddingCache() {
    m_groupHeaderRowsValid = false;
    m_paddingBefore.clear();
    m_paddingBefore.reserve(m_groupPaddingRows.size());
    m_totalPaddingRows = 0;
    for (int64_t padding : m_groupPaddingRows) {
        m_paddingBefore.push_back(m_totalPaddingRows);
        m_totalPaddingRows += padding;
    }
}

// The group header rows here too rather than leaving them to the first query, so the pass is paid once at a defined point
// instead of landing on whichever draw or hit test comes first. baseRowForGroupHeader still builds them lazily if an input
// changes after this.
//
// One pass over each list. Both rise (the preconditions), so the last group starting at or before a subgroup only moves on,
// and so does the count of subgroups starting before it.
void LayoutModel::rebuildSubgroupRowCache() {
    rebuildSubgroupRows();
    if (!m_notes.empty()) rebuildNoteRows();
}

void LayoutModel::rebuildSubgroupRows() {
    rebuildGroupHeaderRows();

    const std::vector<int64_t> &starts = m_groupStarts.values();
    const std::vector<int64_t> &subgroups = m_subgroupStarts.values();
    m_groupFirstSubgroup.assign(starts.size() + 1, (int64_t)subgroups.size());
    size_t before = 0;
    for (size_t g = 0; g < starts.size(); g++) {
        while (before < subgroups.size() && subgroups[before] < starts[g]) before++;
        m_groupFirstSubgroup[g] = (int64_t)before;
    }

    if (starts.empty()) {
        // What baseRowForSubgroupAtPlaylistIndex gives with no groups: the index itself.
        m_subgroupRows = subgroups;
        return;
    }
    const bool hasHeader = hasHeaderRow();
    m_subgroupRows.assign(subgroups.size(), 0);
    size_t group = 0;
    before = 0;
    for (size_t i = 0; i < subgroups.size(); i++) {
        const int64_t start = subgroups[i];
        while (group + 1 < starts.size() && starts[group + 1] <= start) group++;
        while (before < subgroups.size() && subgroups[before] < start) before++;
        m_subgroupRows[i] =
            start + (hasHeader ? (int64_t)group + 1 : 0) + (int64_t)before + cumulativePaddingBeforeGroup((int64_t)group);
    }
}

// A group's subgroups, as a range of m_subgroupRows. All of them when the cache wasn't built for the lists there are now, as
// after an input changed with no rebuild since, or the group is out of it: the answers then are a search over every row.
IndexRange LayoutModel::subgroupRowsOfGroup(int64_t group) const {
    const IndexRange all{0, m_subgroupRows.size()};
    if (m_groupFirstSubgroup.size() != m_groupStarts.size() + 1 || all.end != m_subgroupStarts.size()) return all;
    if (group < 0 || (size_t)group + 1 >= m_groupFirstSubgroup.size()) return all;
    const size_t begin = std::min((size_t)read(m_groupFirstSubgroup, group), all.end);
    const size_t end = std::min((size_t)read(m_groupFirstSubgroup, group + 1), all.end);
    return {std::min(begin, end), end};
}

bool LayoutModel::subgroupRowAt(int64_t row, IndexRange within) const {
    const size_t at = firstAtOrAfter(m_subgroupRows, within, row);
    return at < within.end && read(m_subgroupRows, (int64_t)at) == row;
}

// Everything named base... is the layout without notes. Those functions call only each other: a call to the public name in one
// of them would count the notes twice.

int64_t LayoutModel::baseRowCount() const {
    return itemCount + (hasHeaderRow() ? groupCount() : 0) + (int64_t)m_subgroupStarts.size() + m_totalPaddingRows;
}

int64_t LayoutModel::cumulativePaddingBeforeGroup(int64_t group) const {
    if (group <= 0 || m_paddingBefore.empty()) return 0;
    return read(m_paddingBefore, std::min(group, (int64_t)m_paddingBefore.size() - 1));
}

int64_t LayoutModel::groupEnd(int64_t group) const {
    return group + 1 < groupCount() ? read(m_groupStarts, group + 1) : itemCount;
}

int64_t LayoutModel::baseTotalRowsInGroup(int64_t group) const {
    if (group < 0 || group >= groupCount()) return 0;
    const int64_t tracks = groupEnd(group) - read(m_groupStarts, group);
    const int64_t padding = group < (int64_t)m_groupPaddingRows.size() ? read(m_groupPaddingRows, group) : 0;
    const int64_t subgroups = group < (int64_t)subgroupCountPerGroup.size() ? read(subgroupCountPerGroup, group) : 0;
    return (hasHeaderRow() ? 1 : 0) + subgroups + tracks + padding;
}

int64_t LayoutModel::baseGroupIndexForRow(int64_t row) const {
    if (m_groupStarts.empty() || row < 0) return -1;

    int64_t low = 0;
    int64_t high = groupCount() - 1;
    int64_t result = 0;
    while (low <= high) {
        const int64_t middle = (low + high) / 2;
        if (baseRowForGroupHeader(middle) <= row) {
            result = middle;
            low = middle + 1;
        } else {
            high = middle - 1;
        }
    }
    return result;
}

int64_t LayoutModel::baseRowForGroupHeader(int64_t group) const {
    if (group < 0 || group >= groupCount()) return -1;
    if (!m_groupHeaderRowsValid) rebuildGroupHeaderRows();
    return read(m_groupHeaderRows, group);
}

bool LayoutModel::baseIsRowGroupHeader(int64_t row) const {
    if (m_groupStarts.empty() || !hasHeaderRow()) return false;
    return row == baseRowForGroupHeader(baseGroupIndexForRow(row));
}

bool LayoutModel::baseIsRowPaddingRow(int64_t row) const {
    if (m_groupStarts.empty() || m_groupPaddingRows.empty()) return false;
    const int64_t group = baseGroupIndexForRow(row);
    if (group < 0) return false;

    const int64_t rowWithinGroup = row - baseRowForGroupHeader(group);
    const int64_t tracks = groupEnd(group) - read(m_groupStarts, group);
    const int64_t subgroups = group < (int64_t)subgroupCountPerGroup.size() ? read(subgroupCountPerGroup, group) : 0;
    return rowWithinGroup >= tracks + subgroups + (hasHeaderRow() ? 1 : 0);
}

int64_t LayoutModel::basePlaylistIndexForRow(int64_t row) const {
    if (row < 0 || row >= baseRowCount()) return -1;
    if (m_groupStarts.empty()) return row;  // No groups = flat mode

    const int64_t group = baseGroupIndexForRow(row);
    const int64_t groupStartRow = baseRowForGroupHeader(group);

    // A subgroup header on this row is one of this group's: every other group's rows are elsewhere.
    const IndexRange own = subgroupRowsOfGroup(group);
    if (subgroupRowAt(row, own)) return -1;
    if (hasHeaderRow() && row == groupStartRow) return -1;

    int64_t subgroupsAbove = !hasHeaderRow() && subgroupRowAt(groupStartRow, own) ? 1 : 0;
    if (row > groupStartRow + 1) {
        // Subgroup headers in [groupStartRow + 1, row), all of them this group's.
        const size_t first = firstAtOrAfter(m_subgroupRows, own, groupStartRow + 1);
        subgroupsAbove += (int64_t)(firstAtOrAfter(m_subgroupRows, {first, own.end}, row) - first);
    }

    const int64_t rowWithinGroup = row - groupStartRow - subgroupsAbove - (hasHeaderRow() ? 1 : 0);
    const int64_t groupStart = read(m_groupStarts, group);
    if (rowWithinGroup >= groupEnd(group) - groupStart) return -1;  // Padding row
    return groupStart + rowWithinGroup;
}

// The last group starting at or before the track, or the first.
int64_t LayoutModel::groupHoldingIndex(int64_t index) const {
    int64_t group = 0;
    int64_t low = 0;
    int64_t high = groupCount() - 1;
    while (low <= high) {
        const int64_t middle = (low + high) / 2;
        if (read(m_groupStarts, middle) <= index) {
            group = middle;
            low = middle + 1;
        } else {
            high = middle - 1;
        }
    }
    return group;
}

int64_t LayoutModel::baseRowForPlaylistIndex(int64_t index) const {
    if (index < 0 || index >= itemCount) return -1;
    if (m_groupStarts.empty()) return index;
    return baseRowForSubgroupAtPlaylistIndex(index) + (hasSubgroupAtPlaylistIndex(index) ? 1 : 0);
}

std::optional<IndexRange> LayoutModel::playlistIndexRangeForGroup(int64_t group) const {
    if (group < 0 || group >= groupCount()) return std::nullopt;
    return IndexRange{(size_t)read(m_groupStarts, group), (size_t)groupEnd(group)};
}

int64_t LayoutModel::subgroupCountBeforePlaylistIndex(int64_t index) const {
    return (int64_t)firstAtOrAfter(m_subgroupStarts, {0, m_subgroupStarts.size()}, index);
}

bool LayoutModel::hasSubgroupAtPlaylistIndex(int64_t index) const {
    const size_t at = firstAtOrAfter(m_subgroupStarts, {0, m_subgroupStarts.size()}, index);
    return at < m_subgroupStarts.size() && read(m_subgroupStarts, (int64_t)at) == index;
}

int64_t LayoutModel::albumStart(int64_t index) const {
    if (m_groupStarts.empty() || index < 0 || index >= itemCount) return -1;
    const int64_t group = groupIndexForRow(rowForPlaylistIndex(index));
    return isGroupDetected(group) ? read(m_groupStarts, group) : -1;
}

bool LayoutModel::hasHeader(int64_t index) const {
    if (index < 0 || index >= itemCount) return false;
    return albumStart(index) == index || hasSubgroupAtPlaylistIndex(index);
}

bool LayoutModel::baseIsRowSubgroupHeader(int64_t row) const {
    return row >= 0 && subgroupRowAt(row, {0, m_subgroupRows.size()});
}

std::optional<size_t> LayoutModel::baseSubgroupAtRow(int64_t row) const {
    if (row < 0) return std::nullopt;
    const size_t at = firstAtOrAfter(m_subgroupRows, {0, m_subgroupRows.size()}, row);
    if (at >= m_subgroupRows.size() || m_subgroupRows[at] != row) return std::nullopt;
    return at;
}

int64_t LayoutModel::baseRowForSubgroupAtPlaylistIndex(int64_t index) const {
    if (m_groupStarts.empty()) return index;
    const int64_t group = groupHoldingIndex(index);
    return index + (hasHeaderRow() ? group + 1 : 0) + subgroupCountBeforePlaylistIndex(index) +
           cumulativePaddingBeforeGroup(group);
}

bool LayoutModel::isGroupDetected(int64_t group) const {
    return group >= 0 && (size_t)group >= detectedGroups.begin && (size_t)group < detectedGroups.end;
}

IndexRange LayoutModel::detectedPartOf(IndexRange groups) const {
    return {std::clamp(groups.begin, detectedGroups.begin, detectedGroups.end),
            std::clamp(groups.end, detectedGroups.begin, detectedGroups.end)};
}

double LayoutModel::baseHeightForRow(int64_t row) const {
    if (m_albumInset > 0 && !m_groupStarts.empty()) {
        const int64_t group = baseGroupIndexForRow(row);
        if (row == baseRowForGroupHeader(group)) return headerHeight;
        const int64_t end = group + 1 < groupCount() ? baseRowForGroupHeader(group + 1) : baseRowCount();
        return row + 1 == end ? m_albumInset : rowHeight;
    }
    return baseIsRowGroupHeader(row) ? headerHeight : rowHeight;
}

double LayoutModel::baseYOffsetForRow(int64_t row) const {
    if (row < 0) return 0;
    if (row >= baseRowCount()) return baseTotalContentHeight();

    int64_t headerRowsBefore = 0;
    double paddingAdjustment = 0;
    if (hasHeaderRow() && !m_groupStarts.empty()) {
        // The last group whose header row is <= row. Headers strictly before row: group + 1 when its header is above
        // row, group when row is that header itself or precedes the first one.
        const int64_t group = baseGroupIndexForRow(row);
        headerRowsBefore = baseRowForGroupHeader(group) < row ? group + 1 : group;
        // Only completed groups have a short bottom row before this row.
        paddingAdjustment = (double)group * paddingDelta(m_albumInset, rowHeight);
    }
    const double extraHeaderHeight = (double)headerRowsBefore * (headerHeight - rowHeight);
    return (double)row * rowHeight + extraHeaderHeight + paddingAdjustment;
}

double LayoutModel::baseTotalContentHeight() const {
    const double headerRows = (double)(hasHeaderRow() ? groupCount() : 0);
    const double extraHeaderHeight = headerRows * (headerHeight - rowHeight);
    const double paddingAdjustment = headerRows * paddingDelta(m_albumInset, rowHeight);
    return (double)baseRowCount() * rowHeight + extraHeaderHeight + paddingAdjustment;
}

double LayoutModel::basePixelHeightForGroup(int64_t group) const {
    const int64_t headerRows = hasHeaderRow() ? 1 : 0;
    return (double)headerRows * headerHeight + (double)(baseTotalRowsInGroup(group) - headerRows) * rowHeight +
           paddingDelta(m_albumInset, rowHeight);
}

int64_t LayoutModel::baseRowAtY(double y) const {
    if (y < 0 || y >= baseTotalContentHeight()) return -1;

    int64_t low = 0;
    int64_t high = baseRowCount() - 1;
    while (low <= high) {
        const int64_t middle = (low + high) / 2;
        const double top = baseYOffsetForRow(middle);
        const double height = baseHeightForRow(middle);
        if (y < top) {
            high = middle - 1;
        } else if (y >= top + height) {
            low = middle + 1;
        } else {
            return middle;
        }
    }
    return -1;
}

// A position N's true y is baseYOffsetForRow(N), the same geometry the view's drop indicator is drawn at. Scoring must use it:
// group headers are taller than rows, so N * rowHeight would drift below the cursor by the extra height above.
int64_t LayoutModel::baseDropPositionNearY(double y, int64_t radius) const {
    const int64_t totalRows = baseRowCount();
    if (totalRows == 0) return 0;

    int64_t baseRow = baseRowAtY(y);
    if (baseRow < 0) baseRow = y <= 0 ? 0 : totalRows;
    const int64_t scanStart = std::max<int64_t>(0, baseRow - radius);
    const int64_t scanEnd = std::min(totalRows, baseRow + radius);

    int64_t bestPosition = totalRows;
    double bestDistance = DBL_MAX;
    // A position is valid before a track's row, and after one that padding, a header or the end follows. Each needs the
    // index at pos and at pos - 1, a nested search apiece, so the one before is carried over: this runs per mouse move.
    int64_t previous = scanStart > 0 ? basePlaylistIndexForRow(scanStart - 1) : -1;
    for (int64_t pos = scanStart; pos <= scanEnd; pos++) {
        const int64_t current = pos < totalRows ? basePlaylistIndexForRow(pos) : -1;
        const bool valid = current >= 0 || previous >= 0;
        previous = current;
        if (!valid) continue;
        const double distance = std::fabs(y - (pos >= totalRows ? baseTotalContentHeight() : baseYOffsetForRow(pos)));
        if (distance < bestDistance) {
            bestDistance = distance;
            bestPosition = pos;
        }
    }
    return bestPosition;
}

int64_t LayoutModel::baseInsertionPlaylistIndexForDropRow(int64_t row) const {
    if (row < 0) return -1;
    const int64_t totalRows = baseRowCount();
    for (int64_t r = row; r < totalRows; r++) {
        const int64_t index = basePlaylistIndexForRow(r);
        if (index >= 0) return index;
    }
    return -1;
}

// --- Notes ---

void LayoutModel::setNotes(std::vector<LayoutNote> notes) {
    m_notes = std::move(notes);
    m_noteTops.assign(1, 0);
    for (const LayoutNote &note : m_notes) m_noteTops.push_back(m_noteTops.back() + note.height);
    rebuildNoteRows();
}

// The row each note stands above: the track for one under the header, else its group's header if its track starts a
// group, else its track's disc header, else the track; for the end, the row count.
void LayoutModel::rebuildNoteRows() {
    m_noteBaseRows.clear();
    m_notePlaces.clear();
    m_noteOpensGroup.clear();
    for (const LayoutNote &note : m_notes) {
        bool opens = false;
        const int64_t at = std::clamp(note.at, (int64_t)0, std::max(itemCount, (int64_t)0));
        int64_t row = baseRowCount();
        if (at < itemCount) {
            row = baseRowForPlaylistIndex(at);
            const int64_t group = baseGroupIndexForRow(row);
            const bool starts = group >= 0 && m_groupStarts[(size_t)group] == at;
            if (note.underHeader) {
                opens = starts && row == baseRowForGroupHeader(group);
            } else if (starts) {
                row = baseRowForGroupHeader(group);
            } else if (group >= 0 && hasSubgroupAtPlaylistIndex(at)) {
                row = baseRowForSubgroupAtPlaylistIndex(at);
            }
        }
        m_notePlaces.push_back(at);
        // They rise, whatever order the notes came in: the searches need that.
        if (!m_noteBaseRows.empty()) row = std::max(row, m_noteBaseRows.back());
        m_noteBaseRows.push_back(row);
        m_noteOpensGroup.push_back(opens);
    }
}

// The notes shown above this row. Note k is on row base[k] + k, and those rise.
int64_t LayoutModel::notesAboveRow(int64_t row) const {
    int64_t low = 0, high = (int64_t)m_noteBaseRows.size();
    while (low < high) {
        const int64_t middle = low + (high - low) / 2;
        if (m_noteBaseRows[(size_t)middle] + middle < row) low = middle + 1;
        else high = middle;
    }
    return low;
}

// Where a row of the layout without notes is shown: below every note standing above it.
int64_t LayoutModel::rowForBaseRow(int64_t row) const {
    if (row < 0) return row;
    return row + (int64_t)(std::upper_bound(m_noteBaseRows.begin(), m_noteBaseRows.end(), row) - m_noteBaseRows.begin());
}

// The first note below the top of the group whose first row, of the layout without notes, is this.
size_t LayoutModel::firstNoteInsideGroupAtRow(int64_t row) const {
    size_t note = (size_t)(std::upper_bound(m_noteBaseRows.begin(), m_noteBaseRows.end(), row) - m_noteBaseRows.begin());
    while (note > 0 && m_noteBaseRows[note - 1] == row && m_noteOpensGroup[note - 1]) note--;
    return note;
}

// The notes among a group's own rows: not one above its first row, which stands between two groups, nor one at the
// list's end.
IndexRange LayoutModel::notesInsideGroup(int64_t group) const {
    if (group < 0 || group >= groupCount()) return {};
    const int64_t next = group + 1 < groupCount() ? baseRowForGroupHeader(group + 1) : baseRowCount();
    const size_t begin = firstNoteInsideGroupAtRow(baseRowForGroupHeader(group));
    const size_t end = (size_t)(std::lower_bound(m_noteBaseRows.begin(), m_noteBaseRows.end(), next) - m_noteBaseRows.begin());
    return {begin, std::max(begin, end)};
}

int64_t LayoutModel::noteIndexForRow(int64_t row) const {
    if (m_noteBaseRows.empty() || row < 0) return -1;
    const int64_t note = notesAboveRow(row);
    return note < (int64_t)m_noteBaseRows.size() && m_noteBaseRows[(size_t)note] + note == row ? note : -1;
}

int64_t LayoutModel::rowForNote(int64_t note) const {
    if (note < 0 || note >= (int64_t)m_noteBaseRows.size()) return -1;
    return m_noteBaseRows[(size_t)note] + note;
}

bool LayoutModel::isNoteInsideGroup(int64_t note) const {
    if (note < 0 || note >= (int64_t)m_noteBaseRows.size() || m_groupStarts.empty()) return false;
    if (m_noteOpensGroup[(size_t)note]) return true;
    const int64_t row = m_noteBaseRows[(size_t)note];
    return row < baseRowCount() && row != baseRowForGroupHeader(baseGroupIndexForRow(row));
}

// --- Rows as shown: with no notes, the layout's own answer. Otherwise a row is taken to the layout's and back. ---

int64_t LayoutModel::rowCount() const { return baseRowCount() + (int64_t)m_noteBaseRows.size(); }

int64_t LayoutModel::totalRowsInGroup(int64_t group) const {
    const int64_t rows = baseTotalRowsInGroup(group);
    if (m_noteBaseRows.empty()) return rows;
    const IndexRange inside = notesInsideGroup(group);
    return rows + (int64_t)(inside.end - inside.begin);
}

int64_t LayoutModel::groupIndexForRow(int64_t row) const {
    return m_noteBaseRows.empty() ? baseGroupIndexForRow(row) : baseGroupIndexForRow(row - notesAboveRow(row));
}

int64_t LayoutModel::rowForGroupHeader(int64_t group) const {
    const int64_t row = baseRowForGroupHeader(group);
    return m_noteBaseRows.empty() || row < 0 ? row : row + (int64_t)firstNoteInsideGroupAtRow(row);
}

bool LayoutModel::isRowGroupHeader(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseIsRowGroupHeader(row);
    return noteIndexForRow(row) < 0 && baseIsRowGroupHeader(row - notesAboveRow(row));
}

bool LayoutModel::isRowPaddingRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseIsRowPaddingRow(row);
    return noteIndexForRow(row) < 0 && baseIsRowPaddingRow(row - notesAboveRow(row));
}

int64_t LayoutModel::playlistIndexForRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return basePlaylistIndexForRow(row);
    return noteIndexForRow(row) >= 0 ? -1 : basePlaylistIndexForRow(row - notesAboveRow(row));
}

int64_t LayoutModel::rowForPlaylistIndex(int64_t index) const {
    const int64_t row = baseRowForPlaylistIndex(index);
    return m_noteBaseRows.empty() ? row : rowForBaseRow(row);
}

bool LayoutModel::isRowSubgroupHeader(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseIsRowSubgroupHeader(row);
    return noteIndexForRow(row) < 0 && baseIsRowSubgroupHeader(row - notesAboveRow(row));
}

std::optional<size_t> LayoutModel::subgroupAtRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseSubgroupAtRow(row);
    return noteIndexForRow(row) >= 0 ? std::nullopt : baseSubgroupAtRow(row - notesAboveRow(row));
}

int64_t LayoutModel::rowForSubgroupAtPlaylistIndex(int64_t index) const {
    const int64_t row = baseRowForSubgroupAtPlaylistIndex(index);
    return m_noteBaseRows.empty() ? row : rowForBaseRow(row);
}

double LayoutModel::heightForRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseHeightForRow(row);
    const int64_t note = noteIndexForRow(row);
    if (note >= 0) return m_noteTops[(size_t)note + 1] - m_noteTops[(size_t)note];
    return baseHeightForRow(row - notesAboveRow(row));
}

double LayoutModel::yOffsetForRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseYOffsetForRow(row);
    // For a note, the row it stands above: that one's top is where the first note there goes.
    const int64_t above = notesAboveRow(row);
    return baseYOffsetForRow(row - above) + m_noteTops[(size_t)above];
}

double LayoutModel::totalContentHeight() const {
    return m_noteBaseRows.empty() ? baseTotalContentHeight() : baseTotalContentHeight() + m_noteTops.back();
}

double LayoutModel::pixelHeightForGroup(int64_t group) const {
    const double height = basePixelHeightForGroup(group);
    if (m_noteBaseRows.empty()) return height;
    const IndexRange inside = notesInsideGroup(group);
    return height + m_noteTops[inside.end] - m_noteTops[inside.begin];
}

// The first note whose bottom is below y, or the count: the notes before it are above y.
int64_t LayoutModel::firstNoteEndingBelow(double y) const {
    int64_t low = 0, high = (int64_t)m_noteBaseRows.size();
    while (low < high) {
        const int64_t middle = low + (high - low) / 2;
        const int64_t row = rowForNote(middle);
        if (yOffsetForRow(row) + heightForRow(row) <= y) low = middle + 1;
        else high = middle;
    }
    return low;
}

int64_t LayoutModel::rowAtY(double y) const {
    if (m_noteBaseRows.empty()) return baseRowAtY(y);
    if (y < 0) return -1;
    const int64_t above = firstNoteEndingBelow(y);
    const int64_t noteRow = rowForNote(above);
    if (noteRow >= 0 && y >= yOffsetForRow(noteRow)) return noteRow;
    const int64_t row = baseRowAtY(y - m_noteTops[(size_t)above]);
    return row < 0 ? row : row + above;
}

int64_t LayoutModel::dropPositionNearY(double y, int64_t radius) const {
    if (m_noteBaseRows.empty()) return baseDropPositionNearY(y, radius);
    const int64_t above = firstNoteEndingBelow(y);
    const int64_t noteRow = rowForNote(above);
    // On a note, as at the top of the row it stands above.
    const double top = noteRow >= 0 ? yOffsetForRow(noteRow) : DBL_MAX;
    const int64_t row = baseDropPositionNearY(std::min(y, top) - m_noteTops[(size_t)above], radius);
    // Dropped tracks land above the notes at their place, so that is where the position is.
    const int64_t index = baseInsertionPlaylistIndexForDropRow(row);
    const int64_t place = index < 0 ? itemCount : index;
    const auto note = std::lower_bound(m_notePlaces.begin(), m_notePlaces.end(), place);
    if (note != m_notePlaces.end() && *note == place) {
        // But between two albums, not under the header of the one below.
        const size_t first = (size_t)(note - m_notePlaces.begin());
        if (!m_notes[first].underHeader || row >= m_noteBaseRows[first]) return rowForNote((int64_t)first);
    }
    return rowForBaseRow(row);
}

int64_t LayoutModel::insertionPlaylistIndexForDropRow(int64_t row) const {
    if (m_noteBaseRows.empty()) return baseInsertionPlaylistIndexForDropRow(row);
    const int64_t note = noteIndexForRow(row);
    if (note < 0) return baseInsertionPlaylistIndexForDropRow(row - notesAboveRow(row));
    const int64_t at = m_notePlaces[(size_t)note];
    return at < itemCount ? at : -1;
}

JL_COMPONENT_END
