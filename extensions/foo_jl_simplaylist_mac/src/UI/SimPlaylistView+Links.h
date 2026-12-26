//
//  SimPlaylistView+Links.h
//  foo_simplaylist_mac
//
//  The Artist, Album, Date, Genre and BPM links in a playlist panel (unified-search design S43, K6, S48): what of them is
//  the Mac's, and the entry points that SimPlaylistView.mm's and the Rows file's one-line calls use, implemented in
//  SimPlaylistView+Links.mm. core/simplaylist/LinkSession.h has the links and the wait of a click.
//
//  - With linksOffered off, the default, nothing here runs but a test of a flag or of an empty link: no tracking area, no
//    hover, no cursor, no monitor, and every draw is as before.
//  - Where a text is drawn comes from one method a place, which the draw and the hit test share: a List cell's
//    (-cellTextRectForIndex:column:), List's headings in every header style (-headingTextRectForGroup:), Rows' artist line,
//    columns and heading (-rows_artistTextRectForIndex:, -rows_columnTextRectForIndex:, -rows_headingTextRectForGroup:).
//
//  SDK-free, as the view is.
//

#pragma once

#import "SimPlaylistView.h"
#include "Bridge.h"
#include "simplaylist/LinkSession.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

struct LinkState : LinkSession {
    NSTrackingArea *_Nullable area = nil;
    NSTimer *_Nullable timer = nil;
    id _Nullable monitor = nil;  // sees the app's presses, keys and modifiers, only while -links_waiting
    bool insideMonitor = false;  // its block is running, which must not remove it

    // The hovered part of the column's text, NSNotFound for the whole of it.
    NSRange hoverRange() const {
        return hoverPart ? jl::utf16Range(hoverText, *hoverPart) : NSMakeRange(NSNotFound, 0);
    }
};

}  // namespace simplaylist

@interface SimPlaylistView () {
@public  // Tests/SimPlaylistViewNavigateTests.mm and the probe read it
    simplaylist::LinkState _links;
}
@end

@interface SimPlaylistView (Links)

// LinkSession's hoveredPlace.
- (int)links_hoveredPlaceAtIndex:(NSInteger)playlistIndex;

// -updateTrackingAreas' line, and linksOffered's and showsBrowser's setters.
- (void)links_updateTrackingArea;
- (void)links_offeredChanged;

// The mouse: a move or an entry, its going away, and its place read again after a scroll (at once, with the header kinds
// there are) or a reload (a main-queue turn later). cursor: set the cursor whatever it was, as an entry does. NO when
// there are no links now, with no element to reach or during a drag from this view: the cursor is then as without links.
- (BOOL)links_mouseAt:(NSPoint)inWindow asksHeaders:(BOOL)asks cursor:(BOOL)cursor;
- (void)links_mouseGone;
- (void)links_viewportMoved;
- (void)links_layoutReloaded;
// The rows' texts are read again: a hovered genre's place in its cell may be another one now, so it is found again.
- (void)links_textsChanged;

// A press and the mouse coming up, after what they do today; a press that is no longer a click; and one that has become a
// drag.
- (void)links_pressedAt:(NSPoint)inWindow;
- (void)links_mouseUp:(NSEvent *)event;
- (void)links_dropPressed;
- (void)links_dragBegan;
// Whether a click waits: for the interval to pass, to go to its link or edit its tag, or for the tag it has asked for.
- (BOOL)links_waiting;
// A wheel event during the wait.
- (void)links_scrolled:(NSEvent *)event;
// The wait dropped, when there is one: -cancelPendingLink's.
- (void)links_cancelPending;
// Another track, perhaps, where the text clicked was.
- (void)links_tracksMayHaveChanged;

// The wait's end, at a time of the events' clock: the timer's, with now.
- (void)firePendingLinkAt:(NSTimeInterval)now;
// A press, a key or a modifier during the wait, wherever in the app it went: cancels it when core/simplaylist/BrowserLinks.h says so.
- (void)pendingLinkSawEvent:(NSEvent *)event;

// What LinkSession asks of the system (SimPlaylistViewHost.h).
- (BOOL)links_isHitAt:(NSPoint)inWindow;
- (BOOL)links_buttonsDown;
- (BOOL)links_pressOrKeyQueued;  // it stays there
- (void)links_setCursor:(NSCursor *)cursor;
- (void)links_recheckNextTurn;
- (void)links_startTimer:(NSTimeInterval)seconds;
- (void)links_stopTimer;
- (void)links_watchEvents;
- (void)links_stopWatching;

@end

NS_ASSUME_NONNULL_END
