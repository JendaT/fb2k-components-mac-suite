//
//  SimPlaylistView+Links.mm
//  foo_simplaylist_mac
//
//  The Artist, Album, Date, Genre and BPM links (SimPlaylistView+Links.h; unified-search design S43, K6, S48).
//
//  - Hover: mouse moves through a tracking area that exists only while linksOffered is on. Each move asks the delegate
//    first whether links are live, which ends it with none; then whether the view is what the window hits there, as the
//    search results can lie over an embedded Browser; then for the link.
//  - A group header's kind formats its tracks, so it is asked for once a group, from a mouse move. A scroll or a reload
//    never asks in its own pass: one coalesced turn of the main queue later does.
//  - A click: a plain single one starts a wait at its mouse-up, so that a double-click plays as it does anywhere else in
//    the row. While it waits, a local event monitor sees every press, key and modifier of the app, and the first one
//    cancels it. The view's own -mouseDown:, -rightMouseDown: and -keyDown: pass their events to -pendingLinkSawEvent:
//    too: a monitor sees only what goes through -[NSApplication sendEvent:].
//  - A click on a track's text that edits its tag (S47, SimPlaylistView+Edit.h) waits here too, with or without links:
//    -links_mouseUp: begins the one or the other. A header's click has nothing to edit and goes by its own rule.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Links.h"
#import "SimPlaylistView+Edit.h"
#import "SimPlaylistView+ListParts.h"
#import "SimPlaylistView+Styles.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/PlaylistLayoutModel.h"
#include "simplaylist/TagEditRules.h"
#include "simplaylist/TagValues.h"
#include "../Core/CoreNames.h"

#include <algorithm>
#include <cmath>

namespace {

using BrowserLinks::Link;
using BrowserLinks::LinkKind;
using simplaylist::TextPlace;

// BrowserLinks.h has AppKit's values without AppKit.
static_assert(BrowserLinks::kShift == NSEventModifierFlagShift && BrowserLinks::kControl == NSEventModifierFlagControl &&
              BrowserLinks::kOption == NSEventModifierFlagOption && BrowserLinks::kCommand == NSEventModifierFlagCommand);
static_assert(BrowserLinks::kLeftMouseDown == NSEventTypeLeftMouseDown &&
              BrowserLinks::kRightMouseDown == NSEventTypeRightMouseDown &&
              BrowserLinks::kOtherMouseDown == NSEventTypeOtherMouseDown && BrowserLinks::kKeyDown == NSEventTypeKeyDown &&
              BrowserLinks::kFlagsChanged == NSEventTypeFlagsChanged);

constexpr double kScrollDragThreshold = 5;  // -mouseDragged:'s, in points
constexpr double kPointsPerWheelLine = 10;  // a wheel with no precise deltas counts lines

// Round the text, for the underline's and the glyphs' edges.
constexpr CGFloat kHoverMargin = 2;

}  // namespace

@implementation SimPlaylistView (Links)

- (int)links_hoveredPlaceAtIndex:(NSInteger)playlistIndex {
    return _links.hover && _links.hover.index == playlistIndex ? _links.hover.place : -1;
}

#pragma mark - On and off

- (void)links_updateTrackingArea {
    if (_links.area) [self removeTrackingArea:_links.area];
    _links.area = nil;
    if (!self.linksOffered) return;
    _links.area = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingCursorUpdate |
                     NSTrackingInVisibleRect | NSTrackingActiveInActiveApp
               owner:self
            userInfo:nil];
    [self addTrackingArea:_links.area];
}

- (void)links_offeredChanged {
    _links.headerKinds.clear();
    _links.genres = simplaylist::GenreCell{};
    _links.pressed = Link{};
    if (!self.linksOffered) {
        [self links_cancelPending];
        [self links_mouseGone];
    } else if (!self.showsBrowser && _links.hover.place == BrowserLinks::kHeaderPlace) {
        [self links_setHover:Link{} rect:NSZeroRect];
    }
    if (self.linksOffered != (_links.area != nil)) [self links_updateTrackingArea];
}

#pragma mark - The hover

- (void)links_setHover:(const Link &)link rect:(NSRect)rect {
    NSRange range = NSMakeRange(NSNotFound, 0);
    if (link.kind == LinkKind::Genre) {
        for (const simplaylist::GenreCell::Part &part : _links.genres.parts) {
            if (NSEqualRects(part.rect, rect)) range = part.range;
        }
    }
    if (link == _links.hover && NSEqualRects(rect, _links.hoverRect) && NSEqualRanges(range, _links.hoverRange)) return;
    const NSRect before = _links.hover ? _links.hoverRect : NSZeroRect;
    _links.hover = link;
    _links.hoverRect = link ? rect : NSZeroRect;
    _links.hoverRange = range;
    for (const NSRect changed : {before, _links.hoverRect}) {
        if (!NSIsEmptyRect(changed)) [self setNeedsDisplayInRect:NSInsetRect(changed, -kHoverMargin, -kHoverMargin)];
    }
}

- (void)links_setCursor:(NSCursor *)cursor {
    [cursor set];
}

- (void)links_showHand:(bool)hand always:(BOOL)always {
    if (hand == _links.handShown && !always) return;
    _links.handShown = hand;
    [self links_setCursor:hand ? NSCursor.pointingHandCursor : NSCursor.arrowCursor];
}

// Whether a press there would come to this view: what the window hits is the view, or something in it. With no window
// there is nothing above it.
- (BOOL)links_isHitAt:(NSPoint)inWindow {
    NSView *content = self.window.contentView;
    if (!content) return YES;
    NSView *hit = [content hitTest:[content.superview convertPoint:inWindow fromView:nil]];
    return hit == self || [hit isDescendantOf:self];
}

- (BOOL)links_mouseAt:(NSPoint)inWindow asksHeaders:(BOOL)asks cursor:(BOOL)cursor {
    if (!self.linksOffered || self.isDragging || _edit.field) return NO;
    _links.mouseInside = true;
    _links.mouseInWindow = inWindow;
    const BOOL live = [self.delegate playlistViewLinksLive:self];
    const BOOL hit = live && [self links_isHitAt:inWindow];
    Link link;
    NSRect rect = NSZeroRect;
    BOOL undecided = NO;
    if (hit) {
        link = [self links_linkAt:[self convertPoint:inWindow fromView:nil] rect:&rect asksHeaders:asks undecided:&undecided];
        // With clicks set to edit the tag, a row's text promises no opening.
        if (link.place != BrowserLinks::kHeaderPlace && self.linkClick == (long)TagEdit::LinkClick::Edit) link = Link{};
    }
    [self links_setHover:link rect:rect];
    if (undecided) [self links_queueRecheck];
    if (hit) {
        [self links_showHand:(bool)link always:cursor];
    } else if (!live && _links.handShown) {
        [self links_showHand:false always:NO];
    } else {
        _links.handShown = false;  // under another view the cursor is that one's
    }
    return live;
}

- (void)links_mouseGone {
    _links.mouseInside = false;
    _links.genres = simplaylist::GenreCell{};
    [self links_setHover:Link{} rect:NSZeroRect];
    [self links_showHand:false always:NO];
}

// Where the mouse is now, when the last event put it over the view.
- (NSPoint)links_mouseNow {
    return self.window ? self.window.mouseLocationOutsideOfEventStream : _links.mouseInWindow;
}

- (void)links_viewportMoved {
    if (!self.linksOffered || !_links.mouseInside) return;
    [self links_mouseAt:[self links_mouseNow] asksHeaders:NO cursor:NO];
}

- (void)links_layoutReloaded {
    if (!self.linksOffered) return;
    _links.headerKinds.clear();
    _links.genres = simplaylist::GenreCell{};
    _links.pressed = Link{};
    [self links_setHover:Link{} rect:NSZeroRect];
    if (_links.mouseInside) [self links_queueRecheck];
}

- (void)links_textsChanged {
    _links.genres = simplaylist::GenreCell{};
    if (_links.mouseInside && _links.hover.kind == LinkKind::Genre) [self links_queueRecheck];
}

- (void)links_queueRecheck {
    if (_links.recheckQueued) return;
    _links.recheckQueued = true;
    __weak SimPlaylistView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf links_recheck];
    });
}

- (void)links_recheck {
    _links.recheckQueued = false;
    if (_links.mouseInside) [self links_mouseAt:[self links_mouseNow] asksHeaders:YES cursor:NO];
}

#pragma mark - The link at a point

- (Link)links_linkAt:(NSPoint)point rect:(NSRect *)rect asksHeaders:(BOOL)asks undecided:(BOOL *)undecided {
    if (!self.linksOffered || self.displayStyle == simplaylist::kDisplayStyleGrid) return Link{};
    if (!NSPointInRect(point, self.bounds)) return Link{};
    const NSInteger row = [self rowAtPoint:point];
    if (row < 0) return Link{};
    const BOOL rowsStyle = self.displayStyle == simplaylist::kDisplayStyleRows;
    const BOOL underArt = !rowsStyle && self.headerDisplayStyle == 3;  // the heading is under the cover, beside the tracks
    if (underArt ? point.x < self.groupColumnWidth : [self isRowGroupHeader:row]) {
        return [self links_headerLinkAt:point row:row rowsStyle:rowsStyle rect:rect asksHeaders:asks undecided:undecided];
    }
    const NSInteger index = [self playlistIndexForRow:row];
    if (index < 0) return Link{};

    Link link;
    link.index = index;
    NSRect text = NSZeroRect;
    NSString *drawn = nil;
    const NSInteger column = rowsStyle ? [self rows_columnAtX:point.x index:index] : [self columnAtX:point.x];
    if (column >= 0) {
        ColumnDefinition *definition = (rowsStyle ? [self rows_shownColumns] : self.columns)[(NSUInteger)column];
        link.kind = BrowserLinks::columnLink(definition.identifier.UTF8String ?: "", definition.pattern.UTF8String ?: "");
        link.place = (int)column;
        if (link && rowsStyle) {
            text = [self rows_columnTextRectForIndex:index column:column text:&drawn];
        } else if (link) {
            text = [self cellTextRectForIndex:index column:column text:&drawn];
        }
    } else if (rowsStyle) {
        link.kind = LinkKind::Artist;
        link.place = BrowserLinks::kArtistLinePlace;
        text = [self rows_artistTextRectForIndex:index text:&drawn];
    }
    if (!link || !NSPointInRect(point, text)) return Link{};
    if (link.kind == LinkKind::Genre) return [self links_genreAt:point link:link drawn:drawn text:text rect:rect];
    NSString *key = [self.delegate playlistView:self linkKeyOfKind:link.kind atPlaylistIndex:index];
    if (!BrowserLinks::cellLinks(key.UTF8String ?: "", drawn.UTF8String ?: "")) return Link{};
    if (rect) *rect = text;
    return link;
}

// The genre of a cell nearest to a point in its text (S48), the comma being no one's. The cell's genres are read and
// measured once while the mouse stays over it; a text that isn't its tag's values has none.
- (Link)links_genreAt:(NSPoint)point link:(Link)link drawn:(NSString *)drawn text:(NSRect)text rect:(NSRect *)rect {
    simplaylist::GenreCell &cell = _links.genres;
    const TextPlace place{(NSInteger)link.index, link.place};
    if (!(cell.place == place) || ![cell.drawn isEqualToString:drawn] || !NSEqualRects(cell.text, text)) {
        cell = simplaylist::GenreCell{place, [drawn copy], text, {}};
        [self links_readGenresOf:cell];
    }
    const simplaylist::GenreCell::Part *nearest = nullptr;
    CGFloat least = CGFLOAT_MAX;
    for (const simplaylist::GenreCell::Part &part : cell.parts) {
        const CGFloat away = std::max({NSMinX(part.rect) - point.x, point.x - NSMaxX(part.rect), (CGFloat)0});
        if (away >= least) continue;
        least = away;
        nearest = &part;
    }
    if (!nearest) return Link{};
    link.value = nearest->value;
    if (rect) *rect = nearest->rect;
    return link;
}

- (void)links_readGenresOf:(simplaylist::GenreCell &)cell {
    const std::string drawn = cell.drawn.UTF8String ?: "";
    std::vector<std::string> values;
    for (NSString *value in [self.delegate playlistView:self
                                       linkValuesOfKind:LinkKind::Genre
                                        atPlaylistIndex:cell.place.index]) {
        values.push_back(value.UTF8String ?: "");
    }
    const std::vector<std::string> genres = TagValues::genresOf(values);
    std::vector<simplaylist::GenreCell::Part> parts;
    std::vector<NSRange> ranges;
    const auto lengthOf = [&](size_t begin, size_t length) {
        return [[NSString alloc] initWithBytes:drawn.data() + begin length:length encoding:NSUTF8StringEncoding].length;
    };
    for (const TagValues::Part &part : TagValues::parts(values, drawn)) {
        if (!BrowserLinks::cellLinks(genres[part.value], drawn)) continue;
        const NSRange range = NSMakeRange(lengthOf(0, part.begin), lengthOf(part.begin, part.length));
        parts.push_back({genres[part.value], range, NSZeroRect});
        ranges.push_back(range);
    }
    if (parts.empty()) return;
    const std::vector<NSRect> rects =
        self.displayStyle == simplaylist::kDisplayStyleRows
            ? [self rows_columnPartRectsForIndex:cell.place.index column:cell.place.place ranges:ranges]
            : [self cellPartRectsForIndex:cell.place.index column:cell.place.place ranges:ranges];
    for (size_t i = 0; i < parts.size(); i++) {
        parts[i].rect = rects[i];
        if (!NSIsEmptyRect(rects[i])) cell.parts.push_back(parts[i]);
    }
}

// A group header's, in a panel showing the Browser alone: the text first, so that a move past it asks for nothing.
- (Link)links_headerLinkAt:(NSPoint)point
                       row:(NSInteger)row
                 rowsStyle:(BOOL)rowsStyle
                      rect:(NSRect *)rect
               asksHeaders:(BOOL)asks
                 undecided:(BOOL *)undecided {
    if (!self.showsBrowser) return Link{};
    const NSInteger group = [self groupIndexForRow:row];
    if (group < 0 || ![self isGroupDetected:group]) return Link{};
    const NSRect text = rowsStyle ? [self rows_headingTextRectForGroup:group] : [self headingTextRectForGroup:group];
    if (!NSPointInRect(point, text)) return Link{};

    if (_links.headerGeneration != self.layoutGeneration) {
        _links.headerKinds.clear();
        _links.headerGeneration = self.layoutGeneration;
    }
    const NSRange range = [self.layout playlistIndexRangeForGroup:group];
    if (range.location == NSNotFound || range.length == 0) return Link{};
    auto known = _links.headerKinds.find(group);
    if (known == _links.headerKinds.end()) {
        if (!asks) {
            if (undecided) *undecided = YES;
            return Link{};
        }
        const LinkKind kind = range.length > BrowserLinks::kGroupLinkMaxTracks
                                  ? LinkKind::None
                                  : [self.delegate playlistView:self linkKindForGroupRange:range];
        known = _links.headerKinds.emplace(group, kind).first;
    }
    if (known->second == LinkKind::None) return Link{};
    if (rect) *rect = text;
    return Link{known->second, (int64_t)range.location, BrowserLinks::kHeaderPlace, {}};
}

#pragma mark - Clicks

// The link a press or its release is on; none while links lead nowhere, or under another view.
- (Link)links_clickedAt:(NSPoint)inWindow {
    if (!self.linksOffered || ![self.delegate playlistViewLinksLive:self] || ![self links_isHitAt:inWindow]) return Link{};
    return [self links_linkAt:[self convertPoint:inWindow fromView:nil] rect:nil asksHeaders:NO undecided:nil];
}

- (void)links_pressedAt:(NSPoint)inWindow {
    _links.pressed = [self links_clickedAt:inWindow];
}

- (void)links_dropPressed {
    _links.pressed = Link{};
    [self edit_dropPressed];
}

- (void)links_dragBegan {
    [self links_dropPressed];
    if (self.linksOffered) [self links_mouseGone];
}

- (void)links_mouseUp:(NSEvent *)event {
    const Link pressed = _links.pressed;
    const TextPlace text = _edit.pressed;
    const bool wasOnlySelected = _edit.wasOnlySelected;
    [self links_dropPressed];
    if (!pressed && !text) return;
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    const Link released = [self links_clickedAt:event.locationInWindow];
    if (!BrowserLinks::sameLink(pressed, released)) return;
    if (pressed.place == BrowserLinks::kHeaderPlace) {
        if (BrowserLinks::startsPending(pressed, released, self.isDragging, event.modifierFlags, event.clickCount)) {
            [self links_beginWaitAt:event.timestamp link:pressed text:TextPlace{}];
        }
        return;
    }
    const bool option = (event.modifierFlags & NSEventModifierFlagOption) != 0;
    const TagEdit::ClickAction action = TagEdit::clickAction((bool)pressed, (bool)text, wasOnlySelected, option,
                                                             (TagEdit::LinkClick)self.linkClick);
    if (action == TagEdit::ClickAction::None) return;
    const bool opens = action == TagEdit::ClickAction::OpenLink;
    const bool samePlace = opens || [self edit_placeAt:point] == text;
    if (!TagEdit::startsWait(_edit.pressModifiers, event.modifierFlags, self.isDragging, event.clickCount, samePlace)) return;
    [self links_beginWaitAt:event.timestamp link:opens ? pressed : Link{} text:opens ? TextPlace{} : text];
}

- (void)links_beginWaitAt:(NSTimeInterval)now link:(const Link &)link text:(const TextPlace &)text {
    [self links_cancelPending];
    _links.pending = link;
    _links.pendingEdit = text;
    if (text) [self edit_waitBegins:text];
    _links.scrolled = 0;
    [self links_waitUntil:BrowserLinks::pendingDeadline(now, NSEvent.doubleClickInterval) from:now];
}

- (BOOL)links_waiting {
    return _links.pending || _links.pendingEdit || _edit.preparing;
}

- (void)links_waitUntil:(NSTimeInterval)deadline from:(NSTimeInterval)now {
    _links.deadline = deadline;
    [self links_armTimerFrom:now];
    [self links_watchEvents];
}

// The one-shot timer for the rest of the wait, in the common modes: a menu tracking its items must not hold it back, as
// opening the menu has cancelled it.
- (void)links_armTimerFrom:(NSTimeInterval)now {
    [_links.timer invalidate];
    __weak SimPlaylistView *weakSelf = self;
    _links.timer = [NSTimer timerWithTimeInterval:MAX(0, _links.deadline - now)
                                          repeats:NO
                                            block:^(NSTimer *timer) {
        [weakSelf firePendingLinkAt:NSProcessInfo.processInfo.systemUptime];
    }];
    [NSRunLoop.mainRunLoop addTimer:_links.timer forMode:NSRunLoopCommonModes];
}

- (void)links_watchEvents {
    if (_links.monitor) return;
    __weak SimPlaylistView *weakSelf = self;
    _links.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown |
                                                                   NSEventMaskOtherMouseDown | NSEventMaskKeyDown |
                                                                   NSEventMaskFlagsChanged
                                                           handler:^NSEvent *_Nullable(NSEvent *event) {
        [weakSelf links_monitorSaw:event];
        return event;
    }];
}

- (void)links_monitorSaw:(NSEvent *)event {
    _links.insideMonitor = true;
    [self pendingLinkSawEvent:event];
    _links.insideMonitor = false;
}

- (void)pendingLinkSawEvent:(NSEvent *)event {
    if ([self links_waiting] && BrowserLinks::cancelsPending(event.type, event.modifierFlags)) [self links_cancelPending];
}

- (void)links_scrolled:(NSEvent *)event {
    if (![self links_waiting]) return;
    const double scale = event.hasPreciseScrollingDeltas ? 1 : kPointsPerWheelLine;
    _links.scrolled += std::hypot(event.scrollingDeltaX, event.scrollingDeltaY) * scale;
    if (BrowserLinks::scrollCancels(_links.scrolled, kScrollDragThreshold)) [self links_cancelPending];
}

- (void)links_cancelPending {
    _links.pending = Link{};
    _links.pendingEdit = TextPlace{};
    [self edit_dropAsked];
    [_links.timer invalidate];
    _links.timer = nil;
    if (!_links.monitor) return;
    if (!_links.insideMonitor) {
        [NSEvent removeMonitor:_links.monitor];
        _links.monitor = nil;
        return;
    }
    // Not from inside its own block: a turn later, unless another click has begun a wait by then, which keeps it.
    __weak SimPlaylistView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf links_stopWatchingIfIdle];
    });
}

- (void)links_stopWatchingIfIdle {
    if (![self links_waiting]) [self links_cancelPending];
}

- (BOOL)links_buttonsDown {
    return NSEvent.pressedMouseButtons != 0;
}

- (BOOL)links_pressOrKeyQueued {
    return [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown |
                                        NSEventMaskKeyDown
                              untilDate:NSDate.distantPast
                                 inMode:NSDefaultRunLoopMode
                                dequeue:NO] != nil;
}

- (void)firePendingLinkAt:(NSTimeInterval)now {
    if (![self links_waiting]) return;
    if (!BrowserLinks::pendingDue(_links.deadline, now)) {
        [self links_armTimerFrom:now];
        return;
    }
    if (_edit.preparing) {  // the tag asked for hasn't come in time
        [self links_cancelPending];
        return;
    }
    // Asked while the click still waits: the look at the queue may run what is due on main, and what cancels a wait there,
    // such as an edit of the playlist, must find this one.
    const Link link = _links.pending;
    const TextPlace text = _links.pendingEdit;
    const bool goes = !BrowserLinks::fireCancels([self links_buttonsDown], [self links_pressOrKeyQueued]) &&
                      (text || [self.delegate playlistViewLinksLive:self]);  // NO once the last element has gone
    if (_links.pending != link || !(_links.pendingEdit == text)) return;
    if (goes && text) {
        _links.pendingEdit = TextPlace{};
        [self edit_prepareAt:now];
        return;
    }
    [self links_cancelPending];
    if (!goes) return;
    [self.delegate playlistView:self
                   navigateLink:link.kind
                          value:[NSString stringWithUTF8String:link.value.c_str()] ?: @""
                atPlaylistIndex:(NSInteger)link.index];
}

@end
