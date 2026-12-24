//
//  SimPlaylistColumnsController.h
//  foo_simplaylist_mac
//
//  A panel's column list: the header bar's delegate, the column menu, persistence,
//  fitting the columns to the panel (Core/ColumnFitter.h), and formatting row values
//  with the compiled column scripts. Rows' own set too (K3), from its first use on:
//  loaded, shown and formatted here, changed only in the Preferences. A click on a column's cell and the menu's sort items
//  go to the host, which sorts (p9-design P9-7); the bar's chevron is set here.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistHeaderBar.h"
#include "simplaylist/ColumnSort.h"
#include "../Core/CoreNames.h"
#include "../fb2k_sdk.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

@class ColumnDefinition;
@class SimPlaylistColumnsController;
@class SimPlaylistView;

@protocol SimPlaylistColumnsHost <NSObject>
// Column set or order changed: cached row strings are stale.
- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller;
// The playlist the panel shows, -1 for none. The queue map is built for it.
- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller;
// The Display Style submenu's item (UI/SimPlaylistStyleMenu.h), a new one each call; the column menu ends with it, after
// a separator. nil for none.
- (nullable NSMenuItem *)columnsControllerDisplayStyleItem:(SimPlaylistColumnsController *)controller;
// The header sort (p9-design P9-7). What the column menu's sort block shows for this column, the stored one under the
// pointer: core/simplaylist/ColumnSort.h's headerSortItems, from whether the column can sort, the commands' state and the panel's mark.
- (std::vector<simplaylist::HeaderSortItem>)columnsController:(SimPlaylistColumnsController *)controller
                                           sortStateForColumn:(ColumnDefinition *)column;
// A click on its cell (descending nil: the next direction, P9-D12) or a sort item (@NO ascending, @YES descending).
- (void)columnsController:(SimPlaylistColumnsController *)controller
             sortByColumn:(ColumnDefinition *)column
                direction:(nullable NSNumber *)descending;
// The menu's Undo Sort: the host's undo on the panel's playlist, as Cmd+Z.
- (void)columnsControllerUndoSort:(SimPlaylistColumnsController *)controller;
@end

@interface SimPlaylistColumnsController : NSObject <SimPlaylistHeaderBarDelegate>

// The host is held weakly. Loads the column list from config. forceFill: the panel is hosted by the shell, so its
// fitter's display list fills the width with a copy of one column (Core/ColumnFitter.h), for display only. NO in
// classic, where the display list is the stored one. Fixed for the controller's life.
- (instancetype)initWithHost:(id<SimPlaylistColumnsHost>)host forceFill:(BOOL)forceFill NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Becomes the bar's delegate, gives both the column list and the group column width,
// and starts listening for changes from other panels and the custom-column editor.
- (void)attachHeaderBar:(SimPlaylistHeaderBar *)bar
                   view:(SimPlaylistView *)view
             scrollView:(NSScrollView *)scrollView;

// What the panel shows, as the stored objects. The stored layout may also hold hidden columns. The header and
// the view draw the fitter's display list, which has the same indices.
@property (nonatomic, readonly) NSArray<ColumnDefinition *> *columns;

// Fit stretch columns to the panel. The panel calls it once, at the end of -loadView.
- (void)refit;

// The same, only if the clip view's width has changed since the last fit. Call when
// the view's clip shows a new width (playlistView:visibleWidthDidChange:): a legacy
// scroller appearing or going changes the room the columns have with no change to the
// scroll view's frame, and a height change alone, such as a horizontal scroller during
// a column drag, is no reason to refit. The view sizes its document after it.
- (void)refitIfClipWidthChanged;

// One row's column values, nil if the index is out of range. May throw from the SDK:
// the caller guards.
- (nullable NSArray<NSString *> *)valuesForIndex:(NSInteger)index inPlaylist:(t_size)playlist queueStyle:(NSInteger)style;

// Rows' set (K3), for a panel whose style is becoming Rows, before its view takes the settings: the view gets what it
// shows (rowsColumns), and from then on every change of the set. The first call reads the stored layout and saves the
// repair it may need. readOnly, for a Display Style preview, which promises no config write, makes neither that repair nor
// a malformed document's copy; the next call without it does. Any other call does nothing.
- (void)loadRowsColumnsReadOnly:(BOOL)readOnly;

// One row's text for the Rows style (p6-design Y5, K3): its title and artist, formatted with %title% and [%artist%] in
// playlist context, then one string for each column the set shows, as Rows draws it. The scripts compile on first use and
// again after a change of the set. nil if the index is out of range. May throw from the SDK: the caller guards.
- (nullable NSArray<NSString *> *)rowsTextForIndex:(NSInteger)index
                                        inPlaylist:(t_size)playlist
                                        queueStyle:(NSInteger)style;

// The queue changed: queue positions are stale.
- (void)invalidateQueueMap;

// The header bar's sort chevron (P9-7): on the column with this sort key (+[SimPlaylistHeaderBar sortKeyForColumn:]),
// pointing which way, nil for none. Kept across every change of columns: a column with that key shows it wherever it is.
- (void)setSortIndicatorColumnIdentifier:(nullable NSString *)identifier descending:(BOOL)descending;

// The column menu's sort block for the shown column at this index, as the menu builds it: the host's sort items, each
// targeting this object. Empty for an index with no column.
- (NSArray<NSMenuItem *> *)sortMenuItemsForColumn:(NSInteger)columnIndex;

// The view changed the group column width itself (Ctrl+scroll). Ignored while the column is hidden.
- (void)viewDidChangeGroupColumnWidth:(CGFloat)newWidth;

// What's stored for the group column width may have moved. It's shown unless a gesture on this
// panel is under way: the view is ahead of what's stored then, and the gesture's end stores it.
// While the column is hidden, 0 stays shown.
- (void)applyStoredGroupColumnWidth;

// The display style has no group column (Rows and Grid, D173): the view and the header show it at 0, which is never
// stored, and a gesture's ticks are ignored, so Ctrl+scroll resizes nothing. A gesture under way when it hides ends
// first, stored as its own end would store it. NO shows the stored width again. Before -attachHeaderBar:view:scrollView:
// it only says what the attach shows. Nothing when it's already so.
- (void)setGroupColumnHidden:(BOOL)hidden;
// The same, for an open's adopt of the incoming playlist's style (display-profiles design A.4 case b): a gesture under way
// is stored at once and its SimPlaylistColumnsChangedNotification posted one main-queue hop later
// (-finishGroupColumnGestureDeferringPost), so nothing is posted from inside an open.
- (void)setGroupColumnHiddenDeferringPost:(BOOL)hidden;

// For on_quit: a gesture that hasn't ended, or whose delayed end is still waiting, is stored
// now. Posts nothing: what the other panels would do with a post is not for a host shutting down.
- (void)storeGroupColumnGestureForQuit;

// The Display Style preview (SimPlaylistController+Styles.mm, D179). Its steps from and to List hide and show the group
// column, and each refits the stretch columns to the new room, which a fit back doesn't always undo (ColumnFitter.h). The
// hold keeps the columns' widths as the preview found them, for the room they had. After each step, back at that room,
// -restoreColumnWidthsForPreview puts them back and redraws, so leaving the menu leaves the columns as they were and no
// later save stores what the preview fitted. A step at another room keeps that room's fit. A column change (another
// panel's, the editor's) lets the hold go; the welcome sheet's session takes it again at its next step (below). The
// restore says whether a width moved: the document's width followed, which can show or hide a horizontal scroller and so
// change the clip's height.
- (void)holdColumnWidthsForPreview;
- (BOOL)restoreColumnWidthsForPreview;
- (void)releaseColumnWidthsForPreview;
// List's horizontal scroll, for a preview that begins in List: Rows and Grid are as wide as the clip, so a step there
// takes x to 0. Held as it is; put back, within what the document allows, when a step lands in List again, and the header
// follows through the clip's bounds notification as after any scroll; let go with the widths.
- (void)holdHorizontalOriginForPreview;
- (void)restoreHorizontalOriginForPreview;
// The welcome sheet's session (D313), which leaves the panel in use while the sheet is up. After each of its steps: where
// it left the widths, their room and List's horizontal scroll. Before its next step, the keep and the revert: a change
// since then that no step made takes the hold again as things are now, so neither puts it back. Widths: the user's drag of
// a column on this panel, another panel's drag or the editor's change reaching it (a reload of the layout, which lets the
// hold go: -applyColumns:reason:persist:), a group column width or a clip width that changed the room. The horizontal
// scroll: the user's, while the panel shows List (inList). A menu's session notes nothing, so its hold never moves.
- (void)notePreviewStepLanded;
- (void)holdPreviewAgainIfMovedInList:(BOOL)inList;

@end

#if SIMPLAYLIST_PROBE
// What the panel's -probeDetachFromHost needs. Compiled out of normal builds.
@interface SimPlaylistColumnsController (OpenPathProbe)
// Stops hearing column changes, for good.
- (void)probeDetachFromHost;
// The shown column that fills the panel's width, -1 for none: the fitter's fill index. -1 with forceFill NO (classic),
// a shell panel's fill column otherwise, -1 there too with no columns.
- (NSInteger)probeFillIndex;
// The width the stored layout has for a shown column, -1 if it has no entry for it or can't be read whole.
- (double)probeStoredWidthAt:(NSInteger)index;
// The queue column's map for the panel's playlist as the column builds it now, whether or not a queue column is shown:
// row (playlist index) to its 1-based queue position. With Browsing on, in a role playlist, entries by handle too (W15,
// D223), which marks queue_map.
- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap;
@end
#endif

NS_ASSUME_NONNULL_END
