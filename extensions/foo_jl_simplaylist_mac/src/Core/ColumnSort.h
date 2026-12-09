//
//  ColumnSort.h
//  foo_simplaylist_mac
//
//  A column header's sort (p9-design P9-7, P9-D12, P9-D13, N2, N4): what a column sorts by, which way a click sorts,
//  the panel's mark of its last sort, and the header menu's sort items. Pure C++: no SDK, no Foundation, so
//  Tests/ColumnSortTests.cpp builds it as plain C++. The column's kind comes in as isQueuePosition, not as ColumnKind,
//  which an Objective-C header declares (N2).
//
//  The host's sort compares each track's sort string with CFStringCompare, kCFCompareLocalized | kCFCompareNumerically
//  (SDK pfc/obj-c.mm:138), and keeps ties in their order both ways (metadb_handle_list.cpp's compare falls back to the
//  original index, and multiplies only the text's result by the direction). So "%length%" sorts by %length_seconds%:
//  "1:02:03" would come before "59:00" as text, and %length_seconds_fp%'s fraction digits compare as whole numbers
//  (".333333" after ".5").
//

#pragma once

#include "PlaylistRef.h"

#include <cctype>
#include <cstddef>
#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

// One column as the sort sees it, at click time.
struct ColumnSortInput {
    std::string identifier;  // "builtin.title", "sdk.{...}", "custom.<uuid>", "legacy.<name>", or empty
    std::string pattern;     // the display pattern
    bool isQueuePosition = false;  // ColumnKindQueuePosition: its cells come from the queue, not from a pattern
    // A provider column's columnSortScript (playlistColumnProvider.h:16): nullopt for any other column, and for a provider
    // that returned null; an empty one counts as none.
    std::optional<std::string> providerSortScript;
    // A provider column flagged flag_positionDependant (playlistColumnProvider.h:26): its value is the track's place.
    bool providerPositionDependent = false;
};

namespace column_sort_detail {

inline std::string lowered(const std::string &text) {
    std::string out = text;
    for (char &c : out) c = (char)std::tolower((unsigned char)c);
    return out;
}

inline bool blank(const std::string &text) {
    for (char c : text) {
        if (!std::isspace((unsigned char)c)) return false;
    }
    return true;
}

}  // namespace column_sort_detail

// Fields whose value is the track's place in the playlist. The sort runs with no playlist hook (P9-D11), so they have no
// value there, and the column can't sort.
inline bool patternIsPositionDependent(const std::string &pattern) {
    const std::string text = column_sort_detail::lowered(pattern);
    return text.find("%list_index%") != std::string::npos || text.find("%list_total%") != std::string::npos;
}

// What the column sorts by (P9-D13), nullopt when it can't sort:
// - not sortable: the queue position, a provider column that's position-dependent, an empty pattern (Playing), and any
//   pattern with %list_index% or %list_total%;
// - a provider column with a sort script: that script;
// - a pattern that is exactly %length%, in any case: %length_seconds%;
// - anything else: its display pattern.
inline std::optional<std::string> columnSortPattern(const ColumnSortInput &input) {
    if (input.isQueuePosition || input.providerPositionDependent) return std::nullopt;
    std::string pattern = input.pattern;
    if (input.providerSortScript && !column_sort_detail::blank(*input.providerSortScript)) {
        pattern = *input.providerSortScript;
    }
    if (column_sort_detail::blank(pattern) || patternIsPositionDependent(pattern)) return std::nullopt;
    if (column_sort_detail::lowered(pattern) == "%length%") return std::string("%length_seconds%");
    return pattern;
}

enum class SortDirection { Ascending, Descending };

// A panel's last header sort while it still describes the list (P9-D14): the playlist, the column and which way. Set
// after the sort's own flush; cleared by an add, a remove, a reorder or a replace of that playlist (the host's undo and
// redo of it among them), a switch, a rebind and the column's removal, never by a change of a track's tags (N14).
// madeUndoPoint (N4): the sort reordered the list with an undo point of its own, so Undo Sort undoes exactly it; false
// for a click that found the list in order already. SortMarkKeeper below holds it and says what ends it.
struct SortMark {
    PlaylistRef ref;
    std::string columnId;
    bool descending = false;
    bool madeUndoPoint = false;
};

// The panel's mark and what ends it (P9-D14, N14, D303), for the controller's header sort category to keep
// (UI/SimPlaylistController+HeaderSort.mm). Each call returns whether the mark changed, for the header bar's chevron to
// follow. Main thread.
//
// The host's undo and redo, Cmd+Z and Undo Sort among them, reach a panel in one of two ways, measured in the sandbox
// (D303): a panel on a playlist that isn't active hears a clear and an add from the bound callback, a flush whose delta
// moved tracks (noteFlush); a panel on the active playlist hears no item event at all, only two playlist switches, and its
// session opens the list again on the switch's handler, or for the panel's own armed Cmd+Z or Undo Sort right after the
// undo (P9-8b), because the layout store marked the playlist since the panel last heard every change to it
// (PlaylistViewportSession::openIfDifferent returns true, noteOpened). Either ends the mark. A
// sort's own reorder ends the mark before it in its flush, and the sort sets the new one after that flush.
class SortMarkKeeper {
public:
    const std::optional<SortMark> &mark() const { return m_mark; }

    // A sort's answer, after its flush (sorted, or in order already): taken only while the panel shows that playlist, so a
    // sort that ended after a switch sets nothing.
    bool set(const SortMark &mark, const std::optional<PlaylistRef> &showing) {
        if (showing != std::optional<PlaylistRef>(mark.ref)) return false;
        m_mark = mark;
        return true;
    }

    // A flush's deltas, anything with ref and movesTracks (PlaylistDelta): one for the mark's playlist whose tracks moved,
    // by an add, a remove, a reorder or a replace, ends it. A change of tags in place doesn't, nor another playlist's.
    template <class Deltas>
    bool noteFlush(const Deltas &deltas) {
        if (!m_mark) return false;
        for (const auto &delta : deltas) {
            if (delta.ref == m_mark->ref && delta.movesTracks) return clear();
        }
        return false;
    }

    // The playlist the panel shows from here on (its open's showing): another one, or none, ends it.
    bool noteShowing(const std::optional<PlaylistRef> &ref) {
        if (m_mark && ref != std::optional<PlaylistRef>(m_mark->ref)) return clear();
        return false;
    }

    // The panel's session opened its playlist for a host event or a rebind (PlaylistViewportSession::openIfDifferent
    // returned true): another playlist, or the one on screen again for an item event no flush brought, as the host's undo
    // and redo of the active playlist are. Ends it.
    bool noteOpened() { return clear(); }

    // Ends it, if there is one: also the panel's columns changing to leave none with its key.
    bool clear() {
        if (!m_mark) return false;
        m_mark.reset();
        return true;
    }

private:
    std::optional<SortMark> m_mark;
};

// A click's direction (P9-D12): Descending only when the panel's live mark is this column, ascending. Any other click
// sorts ascending, the first one included.
inline SortDirection nextSortDirection(const std::optional<SortMark> &mark, const std::string &columnId) {
    if (mark && mark->columnId == columnId && !mark->descending) return SortDirection::Descending;
    return SortDirection::Ascending;
}

// Whether a sort's order leaves every track where it is: order[i] == i for each i. Then the list was in order already,
// and nothing is reordered and no undo point made (P9-D12).
inline bool isIdentityOrder(const std::vector<size_t> &order) {
    for (size_t i = 0; i < order.size(); i++) {
        if (order[i] != i) return false;
    }
    return true;
}

// The header menu's titles, with the column's name in curly quotes.
inline std::string sortAscendingTitle(const std::string &columnName) {
    return "Sort Ascending by \xE2\x80\x9C" + columnName + "\xE2\x80\x9D";
}

inline std::string sortDescendingTitle(const std::string &columnName) {
    return "Sort Descending by \xE2\x80\x9C" + columnName + "\xE2\x80\x9D";
}

inline const char *undoSortTitle() { return "Undo Sort"; }

// What the commands say about a header sort in the panel's playlist now (PlaylistCommands -columnSortState).
enum class ColumnSortState {
    Hidden,    // no playlist past the gate, or fewer than two tracks: nothing to order
    Disabled,  // its lock refuses reordering
    Enabled,
};

// The header menu's sort block, for the column under the pointer, in order (P9-7, N4):
// "Sort Ascending by “Name”" and "Sort Descending by “Name”", enabled only when the column can sort and the state is
// Enabled, the mark's direction checked when the mark is this column's; then "Undo Sort" only while the mark is live and
// its sort made an undo point. The caller adds the separator after them.
enum class HeaderSortItemKind { Ascending, Descending, Undo };

struct HeaderSortItem {
    HeaderSortItemKind kind = HeaderSortItemKind::Ascending;
    std::string title;
    bool enabled = false;
    bool checked = false;
};

inline std::vector<HeaderSortItem> headerSortItems(const std::string &columnName, const std::string &columnId,
                                                   bool sortable, ColumnSortState state,
                                                   const std::optional<SortMark> &liveMark) {
    const bool enabled = sortable && state == ColumnSortState::Enabled;
    const bool markedHere = liveMark && liveMark->columnId == columnId;
    std::vector<HeaderSortItem> items;
    items.push_back({HeaderSortItemKind::Ascending, sortAscendingTitle(columnName), enabled,
                     markedHere && !liveMark->descending});
    items.push_back({HeaderSortItemKind::Descending, sortDescendingTitle(columnName), enabled,
                     markedHere && liveMark->descending});
    if (liveMark && liveMark->madeUndoPoint) items.push_back({HeaderSortItemKind::Undo, undoSortTitle(), true, false});
    return items;
}

}  // namespace simplaylist
