//
//  SimPlaylistController+Find.h
//  foo_simplaylist_mac
//
//  Cmd+F in a panel finds in its playlist (H4, unified-search design S37): find and jump, not a filter. No row is hidden,
//  so the selection, Delete, drag, reorder, undo and grouping work as they do without it.
//
//  - Cmd+F with the view first responder (SimPlaylistView's -playlistViewRequestsFind:) opens the find bar at the panel's
//    top (SimPlaylistFindBar.h), over the band and the column header, the field focused with its text selected. The text
//    stays across openings. The index of the panel's playlist is built off main (Integration/PlaylistFindIndex.h).
//  - Typing marks every match (the view's -setFindMatches:current:), not the selection, and brings the current one into
//    view, the first at or after the last current (core/simplaylist/PlaylistFind.h). Every word must match, as in the own engine.
//  - Return, Cmd+G and the bar's next button go to the next match; Shift+Return, Cmd+Shift+G and its previous button to
//    the previous one; both wrap. Cmd+G and Cmd+Shift+G work from the field and from the view.
//  - Esc closes the bar and selects and focuses the current match, the view first responder; Done closes it alone.
//  - An edit of the panel's playlist or a tag change while it's open builds the index again a moment later (250 ms after
//    the last), and the matches are searched again on it, the current kept by its index. Another playlist shown builds it
//    at once and starts from its first match.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build.
//

#pragma once

#import "SimPlaylistController.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistFindBar;

@interface SimPlaylistController (Find)

// Cmd+F: opens the bar, or with it open focuses its field again, the text selected. Main thread.
- (void)findOpen;
// Cmd+G (backward NO) and Cmd+Shift+G (YES): the next or previous match. NO when the bar is closed.
- (BOOL)findStepBackward:(BOOL)backward;
// Closes the bar, the marks cleared. select: the current match selected and focused (Esc). The view first responder.
- (void)findCloseSelectingCurrent:(BOOL)select;
@property (nonatomic, readonly) BOOL findIsOpen;

// The bar's height while open, 0 closed: -layoutHeaderAndScrollView lays the rest below it and places it at the top.
- (CGFloat)findBarHeight;
- (void)findPlaceBar;

// From the apply path: an edit of the panel's playlist or a tag change while the bar is open builds again, debounced.
- (void)findNoteChanges:(const simplaylist::PlaylistChanges &)changes;
// From the panel side's showing(): the panel shows another playlist, or none; with the bar open its index is built again.
- (void)findNoteShowing;

@end

#if SIMPLAYLIST_PROBE
@interface SimPlaylistController (FindProbe)
// The bar, nil while closed.
@property (nonatomic, readonly, nullable) SimPlaylistFindBar *probeFindBar;
// What the probe's find step reads: the index in, the matches, the current one's 1-based place and playlist index.
@property (nonatomic, readonly) BOOL probeFindReady;
@property (nonatomic, readonly) NSInteger probeFindCount;
@property (nonatomic, readonly) NSInteger probeFindPosition;
@property (nonatomic, readonly) NSInteger probeFindCurrent;
@end
#endif

NS_ASSUME_NONNULL_END
