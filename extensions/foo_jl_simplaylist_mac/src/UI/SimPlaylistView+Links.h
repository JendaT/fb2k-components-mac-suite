//
//  SimPlaylistView+Links.h
//  foo_simplaylist_mac
//
//  The Artist, Album, Date, Genre and BPM links in a playlist panel (unified-search design S43, K6, S48): the view's link
//  state, a class extension whose ivar the main @implementation constructs, and the entry points SimPlaylistView.mm's and
//  the Rows file's one-line calls use, implemented in SimPlaylistView+Links.mm. The rules are core/simplaylist/BrowserLinks.h's.
//
//  - With linksOffered off, the default, nothing here runs but a test of a flag or of an empty link: no tracking area, no
//    hover, no cursor, no monitor, and every draw is as before.
//  - Where a text is drawn comes from one method a place, which the draw and the hit test share: a List cell's
//    (-cellTextRectForIndex:column:), List's headings in every header style (-headingTextRectForGroup:), Rows' artist line,
//    columns and heading (-rows_artistTextRectForIndex:, -rows_columnTextRectForIndex:, -rows_headingTextRectForGroup:).
//  - A Genre cell has a link for each genre it draws (S48): -cellPartRectsForIndex: and -rows_columnPartRectsForIndex: say
//    where each is. The comma between two counts as the nearer one, so there is no gap in which a click means something
//    else.
//
//  SDK-free, as the view is.
//

#pragma once

#import "SimPlaylistView.h"
#include "simplaylist/BrowserLinks.h"
#include "../Core/CoreNames.h"

#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// A text of a track's row, by the playlist index and BrowserLinks::Link's place: what tag editing (S47) edits.
struct TextPlace {
    NSInteger index = -1;
    int place = -1;
    explicit operator bool() const { return index >= 0; }
    friend bool operator==(const TextPlace &a, const TextPlace &b) { return a.index == b.index && a.place == b.place; }
};

// The genres a cell draws (S48), kept while the mouse is over it: which cell, its text and where that is drawn, and each
// genre that is seen.
struct GenreCell {
    TextPlace place;
    NSString *_Nullable drawn = nil;
    NSRect text = NSZeroRect;
    struct Part {
        std::string value;  // as the tag has it
        NSRange range;      // in drawn, UTF-16
        NSRect rect;
    };
    std::vector<Part> parts;
};

struct LinkState {
    // The link under the mouse, underlined, and where its text is drawn; for a genre its part of the column's text (S48),
    // NSNotFound for the whole of it.
    BrowserLinks::Link hover;
    NSRect hoverRect = NSZeroRect;
    NSRange hoverRange = NSMakeRange(NSNotFound, 0);
    GenreCell genres;
    bool handShown = false;  // the cursor this view set last is the pointing hand
    // Where the mouse last was, in the window, while it is over the view: what a scroll or a reload hit-tests again.
    bool mouseInside = false;
    NSPoint mouseInWindow = NSZeroPoint;
    NSTrackingArea *_Nullable area = nil;
    // The link the press in progress was on; none once it has become a drag.
    BrowserLinks::Link pressed;
    // The link whose click waits for the double-click interval to pass, or the text whose click waits to edit its tag (S47),
    // never both; when it is due (the events' clock), and how far the list was scrolled since.
    BrowserLinks::Link pending;
    TextPlace pendingEdit;
    double deadline = 0;
    double scrolled = 0;
    NSTimer *_Nullable timer = nil;
    id _Nullable monitor = nil;     // sees the app's presses, keys and modifiers, only while -links_waiting
    bool insideMonitor = false;     // its block is running, which must not remove it
    // The headers' links by group, asked of the delegate once a group until the layout reloads (headerGeneration).
    std::unordered_map<NSInteger, BrowserLinks::LinkKind> headerKinds;
    uint64_t headerGeneration = 0;
    bool recheckQueued = false;  // the mouse's place is read again on the next main-queue turn
};

}  // namespace simplaylist

@interface SimPlaylistView () {
@public  // Tests/SimPlaylistViewNavigateTests.mm and the probe read it
    simplaylist::LinkState _links;
}
@end

@interface SimPlaylistView (Links)

// The hovered link's place in a track's row or at a group's header, to underline; -1 for none (core/simplaylist/BrowserLinks.h: a
// column's number, kArtistLinePlace, kHeaderPlace).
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
// drag, whose text isn't underlined, nor the hand shown, until the mouse next moves over the view.
- (void)links_pressedAt:(NSPoint)inWindow;
- (void)links_mouseUp:(NSEvent *)event;
- (void)links_dropPressed;
- (void)links_dragBegan;
// Whether a click waits: for the interval to pass, to go to its link or edit its tag, or for the tag it has asked for.
- (BOOL)links_waiting;
// The wait goes on to that time, with the monitor on: for the tag asked for (S47).
- (void)links_waitUntil:(NSTimeInterval)deadline from:(NSTimeInterval)now;
// A wheel event during the wait.
- (void)links_scrolled:(NSEvent *)event;
// The wait dropped, when there is one: -cancelPendingLink's.
- (void)links_cancelPending;

// The link drawn at a point of the view, and its text's rect, a genre's its part's. asks: whether a header whose kind
// isn't known yet is asked for now; with NO it has no link, and *undecided says so.
- (BrowserLinks::Link)links_linkAt:(NSPoint)point
                              rect:(nullable NSRect *)rect
                       asksHeaders:(BOOL)asks
                         undecided:(nullable BOOL *)undecided;

// The wait's end, at a time of the events' clock: the timer's, with now.
- (void)firePendingLinkAt:(NSTimeInterval)now;
// A press, a key or a modifier during the wait, wherever in the app it went: cancels it when core/simplaylist/BrowserLinks.h says so.
- (void)pendingLinkSawEvent:(NSEvent *)event;

// What the wait's end reads: whether a mouse button is down, and whether a press or a key waits in the queue, which it
// leaves there.
- (BOOL)links_buttonsDown;
- (BOOL)links_pressOrKeyQueued;
- (void)links_setCursor:(NSCursor *)cursor;

@end

NS_ASSUME_NONNULL_END
