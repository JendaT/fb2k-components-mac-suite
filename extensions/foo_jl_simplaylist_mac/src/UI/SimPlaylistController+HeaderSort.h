//
//  SimPlaylistController+HeaderSort.h
//  foo_simplaylist_mac
//
//  A column header's sort (p9-design P9-7, P9-D11 to P9-D14, N4, N14): a click on a column's cell, or a sort item of the
//  header menu, sorts the panel's playlist by that column, the whole of it; a second click on the column the panel's mark
//  is on, ascending, reverses it. The order is worked out off main by the commands' host and applied with one undo point
//  and one reorder (PlaylistCommands -sortPanelPlaylistByPattern:descending:completion:), so Cmd+Z, the host's undo,
//  undoes it, and so does the menu's Undo Sort while the mark is live.
//
//  On a click or an item: the column's sort pattern (core/simplaylist/ColumnSort.h's columnSortPattern, a provider column's facts read
//  then); none, a lock that refuses or fewer than two tracks is NSBeep() and nothing more. Otherwise the panel's view is made
//  first responder, so Cmd+Z reaches this panel's playlist; what the callbacks noted is flushed first; the direction is the
//  menu's, or nextSortDirection's for a click; and the commands sort. Sorted: the flush of the reorder, then the mark, its
//  undo point recorded. AlreadyInOrder: the mark with no undo point, so no Undo Sort item. Refused or NoPattern: NSBeep().
//  Dropped, Cancelled and Gone: nothing.
//
//  The mark is cleared by an add, a remove, a reorder or a replace of its playlist in the panel's apply path (a delta's
//  movesTracks), by the panel showing another playlist or none (a switch, a bound panel's target, a role's rebind), by an
//  open the session made for a host event or a rebind (openIfDifferent returning true), and by a change of columns that
//  leaves none with its key. A change of tags (a modify) leaves it. The header bar's chevron follows it. The host's undo
//  and redo, Cmd+Z and Undo Sort among them, end it one of two ways (D303): a bound panel on a playlist that isn't active
//  hears a clear and an add from the bound callback, a delta that moved tracks; a panel on the active playlist hears only
//  two switches, and its session opens the list again for the change no flush brought: on their handler, or, for the
//  panel's own armed Cmd+Z or Undo Sort, right after the undo (P9-8 below). The rules are core/simplaylist/ColumnSort.h's
//  SortMarkKeeper.
//
//  P9-8 (P9-D15, N4, N15): the sort's reorder is the session's own reorder (PlaylistViewportSession::expectOwnReorder), armed
//  right before the reorder and cleared once its flush has run, so that flush opens a window with the new groups instead of
//  keeping the old ones until validation. Cmd+Z and Undo Sort are armed the same way only while the mark is live and its sort
//  made the undo point, and then flush at once; any other undo, and every redo, goes as before. On the active playlist that
//  flush finds nothing, as the host's undo brings the panel no item event (D303), so the list is opened again right after
//  the undo, still armed, through the session's openIfDifferent, which ends the mark, and the switches' handlers that come
//  later find nothing to do (P9-8b, D305). A probe plan's "own_window": false leaves everything unarmed, for the A/B: the
//  list then opens again unarmed on the switches' handler, as in P9-7.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone.
//

#pragma once

#import "SimPlaylistController.h"
#include "simplaylist/ColumnSort.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"

#include <optional>
#include <vector>

namespace simplaylist {
struct PlaylistChanges;
}  // namespace simplaylist

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;
@class PlaylistCommands;

// The panel's commands, which SimPlaylistController.mm's class extension holds: for the category below only.
@interface SimPlaylistController (HeaderSortCommands)
- (PlaylistCommands *)headerSortCommands;
@end

@interface SimPlaylistController (HeaderSort)

// The column menu's sort block for this column (core/simplaylist/ColumnSort.h's headerSortItems).
- (std::vector<simplaylist::HeaderSortItem>)headerSortItemsForColumn:(ColumnDefinition *)column;
// A click (descending nil) or a sort item (@NO, @YES), as above.
- (void)headerSortColumn:(ColumnDefinition *)column descending:(nullable NSNumber *)descending;
// The menu's Undo Sort: the commands' undo of the panel's playlist, as Cmd+Z.
- (void)headerUndoSort;
// Cmd+Z's and Undo Sort's undo of the panel's playlist: armed as the panel's own reorder (P9-8) while the mark is live and its
// sort made the undo point, its flush made at once and, if that flush held nothing for the panel (the active playlist's
// undo), the session's openIfDifferent right after, still armed (P9-8b); otherwise the commands' undo alone.
- (void)undoWithHeaderSortMark;

// What clears the mark: a flush's changes, from the panel's apply path; the playlist the panel now shows, from its open
// (SimPlaylistPanelSide::showing); an open the session made for a host event or a rebind (its openIfDifferent returned
// true: the switch and set-change handlers, a role target's change); a change of the panel's columns.
- (void)headerSortNoteChanges:(const simplaylist::PlaylistChanges &)changes;
- (void)headerSortNoteShowing:(const std::optional<simplaylist::PlaylistRef> &)ref;
- (void)headerSortNoteOpened;
- (void)headerSortNoteColumnsChanged;

@end

#if SIMPLAYLIST_PROBE
// What the probe's sort trial reads and drives (Integration/OpenPathProbe.mm, "Trial kind sort"). Compiled out of normal
// builds.
@interface SimPlaylistController (OpenPathProbeHeaderSort)
// The shown column the trial sorts by: built-in title, else artist, else the first that can sort; -1 for none. *outKind is
// its built-in key ("title", "artist", ...), "custom" or "provider"; *outPattern what it sorts by.
- (NSInteger)probeSortColumnKind:(NSString *_Nullable *_Nonnull)outKind pattern:(NSString *_Nullable *_Nonnull)outPattern;
// The shown column whose sort pattern is nothing (Playing's empty one, the queue's), -1 for none.
- (NSInteger)probeUnsortableColumn;
// Real mouseDown: and mouseUp: on the header bar at the column's cell, its middle, the release travel points to the
// right, with clickCount on both events. NO, with nothing sent, when the bar has no window, is hidden or has no such
// column.
- (BOOL)probeClickHeaderColumn:(NSInteger)index clickCount:(NSInteger)clickCount travel:(double)travel;
// The column menu's sort block for that column, as its menu builds it, for the trial to send an item's action; and the
// shown column's sort key (+[SimPlaylistHeaderBar sortKeyForColumn:]), nil for no such column.
- (NSArray<NSMenuItem *> *)probeSortMenuItemsForColumn:(NSInteger)index;
- (nullable NSString *)probeSortKeyOfColumn:(NSInteger)index;
// The mark as "column=<key> descending=0|1 undo=0|1", nil for none; the header bar's chevron as "<key> 0|1", nil for none;
// whether a sort of this panel's is out.
- (nullable NSString *)probeSortMark;
- (nullable NSString *)probeSortIndicator;
- (BOOL)probeSortRunning;
// P9-8: the session's opens for the panel's own reorder that opened a window where the groups would have stayed, so far.
- (NSInteger)probeOwnWindows;
@end
#endif

NS_ASSUME_NONNULL_END
