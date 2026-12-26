//
//  LayoutModel.h
//  foo_simplaylist_mac
//
//  Pure geometry/index model for the sparse group layout: the arithmetic that maps between playlist indices, display
//  rows, groups, subgroups, padding rows and pixel offsets. The owning view feeds the inputs and asks. Main thread only.
//
//  Tested by tests/LayoutModelTests.cpp and tests/RowMappingBudgetTests.cpp.
//

#pragma once

#include "GroupLayout.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// A row of its own between the others, as tall as its height: above the track at its position, or at the end.
struct LayoutNote {
    int64_t at = 0;            // one past the item count is at the end
    bool underHeader = false;  // directly above the track, below its group and disc header; else above the header
    double height = 0;
};

// PRECONDITIONS the row arithmetic relies on (not enforced at runtime - the
// producer must guarantee them, and persisted data must be validated first):
//   - groupStarts[0] == 0 and groupStarts is strictly increasing, in-range
//   - subgroupStarts is strictly increasing and in-range
//   - subgroupHeaders and subgroupStarts are as long as each other
//   - groupPaddingRows and groupStarts are as long as each other
//   - rebuildPaddingCache runs before rebuildSubgroupRowCache after any change
// Violating the first turns playlistIndexForRow into a negative index and
// blanks the leading rows rather than failing loudly. Estimated groups
// (GroupLayout.h) meet these like any others.
class LayoutModel {
public:
    // --- Inputs (sparse group model) ---
    int64_t itemCount = 0;
    SharedList<std::string> subgroupHeaders;       // one per subgroup
    SharedList<int64_t> subgroupCountPerGroup;
    // Which groups detection found. The others only say where rows go: the first track of one is whichever track comes at
    // that number, and its header has no text. No row or pixel method looks at this. All of them unless set.
    IndexRange detectedGroups{0, SIZE_MAX};

    const SharedList<int64_t> &groupStarts() const { return m_groupStarts; }            // playlist indices
    const SharedList<int64_t> &groupPaddingRows() const { return m_groupPaddingRows; }  // extra rows per group
    const SharedList<int64_t> &subgroupStarts() const { return m_subgroupStarts; }      // playlist indices
    int64_t headerDisplayStyle() const { return m_headerDisplayStyle; }  // 0 = above, 1 = art aligned, 2 = inline, 3 = under art
    void setGroupStarts(SharedList<int64_t> starts);
    void setGroupPaddingRows(SharedList<int64_t> padding);
    void setSubgroupStarts(SharedList<int64_t> starts);
    void setHeaderDisplayStyle(int64_t style);

    // Everything a layout says, at once. The caches are the caller's to rebuild, as after any change.
    void setLayout(const DisplayLayout &layout);

    // --- Pixel metrics (for offset/height queries) ---
    double rowHeight = 22;
    double headerHeight = 28;
    // The heading includes the top inset, or consists solely of the inset when the caption is under the cover. The group's
    // last padding row occupies the bottom inset instead of a full track height.
    double albumInset() const { return m_albumInset; }
    void setAlbumInset(double inset);

    // --- Cache rebuilds ---
    void rebuildPaddingCache();      // the padding before each group, and all of it
    void rebuildSubgroupRowCache();  // each subgroup's header row, one pass (run AFTER rebuildPaddingCache)

    // --- Notes (docs/NOTES.md of the component) ---
    // In order: positions rise, and of those at one track the ones under the header come last. They hold across the
    // rebuilds above. Every row and pixel function below counts them; a note's row has playlist index -1, is no header,
    // subgroup or padding, and is in the group of the row it stands above. A group's rows and height hold only the notes
    // between its own rows and, in a group without a header row, those directly above its first track: it starts there.
    void setNotes(std::vector<LayoutNote> notes);
    int64_t noteIndexForRow(int64_t row) const;  // -1 for a row that isn't a note
    int64_t rowForNote(int64_t note) const;      // -1 for no such note
    bool isNoteInsideGroup(int64_t note) const;  // among one group's own rows, so not between two, nor at the end

    // --- Row mapping. -1 is no row, no group or no track ---
    int64_t rowCount() const;
    int64_t cumulativePaddingBeforeGroup(int64_t group) const;
    int64_t totalRowsInGroup(int64_t group) const;
    int64_t groupIndexForRow(int64_t row) const;
    int64_t rowForGroupHeader(int64_t group) const;
    bool isRowGroupHeader(int64_t row) const;
    bool isRowPaddingRow(int64_t row) const;
    int64_t playlistIndexForRow(int64_t row) const;
    int64_t rowForPlaylistIndex(int64_t index) const;
    std::optional<IndexRange> playlistIndexRangeForGroup(int64_t group) const;  // none for no such group
    int64_t subgroupCountBeforePlaylistIndex(int64_t index) const;
    bool hasSubgroupAtPlaylistIndex(int64_t index) const;
    bool isRowSubgroupHeader(int64_t row) const;
    std::optional<size_t> subgroupAtRow(int64_t row) const;  // which subgroup's header is on this row
    int64_t rowForSubgroupAtPlaylistIndex(int64_t index) const;
    // A track's album: its first track, -1 without groups, past the end and in an estimated one. And whether the track has an
    // album or disc header above it.
    int64_t albumStart(int64_t index) const;
    bool hasHeader(int64_t index) const;

    // --- Detected groups ---
    bool isGroupDetected(int64_t group) const;
    // The part of these groups that's detected. With none, an empty range at the nearest end of the
    // detected ones, so a range inside another stays inside what's left of that one.
    IndexRange detectedPartOf(IndexRange groups) const;

    // --- Pixel geometry ---
    double heightForRow(int64_t row) const;
    double yOffsetForRow(int64_t row) const;
    double totalContentHeight() const;
    double pixelHeightForGroup(int64_t group) const;
    int64_t rowAtY(double y) const;

    // --- Drop geometry ---
    // Closest valid drop position to y: before a track, or after the last track of a group.
    // Position N means "insert before row N"; N == rowCount is the end of the list.
    // Searches +/- radius rows around the row at y, and returns rowCount if none of them
    // is valid. No rows returns 0. Where the place has notes, the row of the first: a drop lands above them.
    int64_t dropPositionNearY(double y, int64_t radius) const;
    // Playlist index a drop at this row inserts before; header, subgroup and padding rows
    // resolve to the next track. -1 means append: out of range, or no track follows.
    int64_t insertionPlaylistIndexForDropRow(int64_t row) const;

private:
    // Under album art uses a thin, textless header for its top inset. This
    // keeps the first track (or disc header) a full row with its own hit area.
    bool hasHeaderRow() const { return m_headerDisplayStyle != 3 || m_albumInset > 0; }
    int64_t groupCount() const { return (int64_t)m_groupStarts.size(); }
    int64_t groupEnd(int64_t group) const;
    int64_t groupHoldingIndex(int64_t index) const;
    void rebuildGroupHeaderRows() const;
    void rebuildSubgroupRows();
    IndexRange subgroupRowsOfGroup(int64_t group) const;
    bool subgroupRowAt(int64_t row, IndexRange within) const;

    // The layout without notes.
    int64_t baseRowCount() const;
    int64_t baseTotalRowsInGroup(int64_t group) const;
    int64_t baseGroupIndexForRow(int64_t row) const;
    int64_t baseRowForGroupHeader(int64_t group) const;
    bool baseIsRowGroupHeader(int64_t row) const;
    bool baseIsRowPaddingRow(int64_t row) const;
    int64_t basePlaylistIndexForRow(int64_t row) const;
    int64_t baseRowForPlaylistIndex(int64_t index) const;
    bool baseIsRowSubgroupHeader(int64_t row) const;
    std::optional<size_t> baseSubgroupAtRow(int64_t row) const;
    int64_t baseRowForSubgroupAtPlaylistIndex(int64_t index) const;
    double baseHeightForRow(int64_t row) const;
    double baseYOffsetForRow(int64_t row) const;
    double baseTotalContentHeight() const;
    double basePixelHeightForGroup(int64_t group) const;
    int64_t baseRowAtY(double y) const;
    int64_t baseDropPositionNearY(double y, int64_t radius) const;
    int64_t baseInsertionPlaylistIndexForDropRow(int64_t row) const;

    void rebuildNoteRows();
    int64_t notesAboveRow(int64_t row) const;
    int64_t rowForBaseRow(int64_t row) const;
    size_t firstNoteInsideGroupAtRow(int64_t row) const;
    IndexRange notesInsideGroup(int64_t group) const;
    int64_t firstNoteEndingBelow(double y) const;

    SharedList<int64_t> m_groupStarts;
    SharedList<int64_t> m_groupPaddingRows;
    SharedList<int64_t> m_subgroupStarts;
    int64_t m_headerDisplayStyle = 0;
    double m_albumInset = 0;

    int64_t m_totalPaddingRows = 0;
    std::vector<int64_t> m_paddingBefore;  // before each group

    // Header row per group, so rowForGroupHeader is O(1) instead of a binary search over subgroupStarts. That one is under
    // groupIndexForRow, which asks it at every step of its own search, which rowAtY asks at every step of its search.
    //
    // Built lazily and dropped by every setter that feeds it, so it can't go stale: built only in rebuildSubgroupRowCache,
    // it would be silently wrong for a caller that sets the header style afterwards.
    mutable std::vector<int64_t> m_groupHeaderRows;
    mutable bool m_groupHeaderRowsValid = false;

    // The header row of each subgroup, in subgroup order, so they rise, and per group the index of its first subgroup, with
    // the count of them all after the last group. Both built by rebuildSubgroupRowCache in one pass over the starts (E1). A
    // query reads them with a binary search, inside its group's subgroups where it knows the group.
    std::vector<int64_t> m_subgroupRows;
    std::vector<int64_t> m_groupFirstSubgroup;

    // The notes as asked for, and of each the place in this list, the row of the layout without notes it stands above, and
    // whether it is under the header of a group without a header row, whose first row it is.
    std::vector<LayoutNote> m_notes;
    std::vector<int64_t> m_notePlaces;
    std::vector<int64_t> m_noteBaseRows;
    std::vector<bool> m_noteOpensGroup;
    std::vector<double> m_noteTops;  // the heights of the notes before each, and of all last
};

JL_COMPONENT_END
