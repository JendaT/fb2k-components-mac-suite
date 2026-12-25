//
//  SimPlaylistView+Links.mm
//  foo_simplaylist_mac
//
//  The Artist, Album, Date, Genre and BPM links (SimPlaylistView+Links.h; unified-search design S43, K6, S48): the events,
//  the tracking area, the cursor, and the timer and the monitor of a click's wait. The rest is LinkSession.h's.
//
//  - Mouse moves come through a tracking area that exists only while linksOffered is on.
//  - The view is what a press would hit there only if the window says so: the search results can lie over an embedded
//    Browser.
//  - While a click waits, a local event monitor sees every press, key and modifier of the app. The view's own -mouseDown:,
//    -rightMouseDown: and -keyDown: pass their events to -pendingLinkSawEvent: too: a monitor sees only what goes through
//    -[NSApplication sendEvent:].
//  - A click on a track's text that edits its tag (S47, SimPlaylistView+Edit.h) waits here too, with or without links.
//
//  SDK-free, as the view is: check_sdk_free compiles this file plain and as the probe build. Every target that links
//  SimPlaylistView.mm links this file too (see SimPlaylistView+Styles.h).
//

#import "SimPlaylistView.h"
#import "SimPlaylistView+Links.h"
#import "SimPlaylistView+Edit.h"
#import "SimPlaylistViewHost.h"
#include "../Core/CoreNames.h"

using simplaylist::ListViewHost;

static std::optional<BrowserLinks::InputEvent> inputEvent(NSEventType type) {
    switch (type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown: return BrowserLinks::InputEvent::Press;
        case NSEventTypeKeyDown: return BrowserLinks::InputEvent::Key;
        case NSEventTypeFlagsChanged: return BrowserLinks::InputEvent::Modifiers;
        default: return {};
    }
}

@implementation SimPlaylistView (Links)

- (int)links_hoveredPlaceAtIndex:(NSInteger)playlistIndex {
    return _links.hoveredPlace(playlistIndex);
}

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
    ListViewHost host(self);
    _links.offeredChanged(host, _edit);
    if (self.linksOffered != (_links.area != nil)) [self links_updateTrackingArea];
}

#pragma mark - The mouse

- (BOOL)links_mouseAt:(NSPoint)inWindow asksHeaders:(BOOL)asks cursor:(BOOL)cursor {
    ListViewHost host(self);
    return _links.mouse(host, _edit, jl::point(inWindow), asks, cursor);
}

- (void)links_mouseGone {
    ListViewHost host(self);
    _links.mouseGone(host);
}

- (void)links_viewportMoved {
    ListViewHost host(self);
    _links.viewportMoved(host, _edit);
}

- (void)links_layoutReloaded {
    ListViewHost host(self);
    _links.layoutReloaded(host);
}

- (void)links_textsChanged {
    ListViewHost host(self);
    _links.textsChanged(host);
}

- (void)links_recheckNextTurn {
    __weak SimPlaylistView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf links_recheck];
    });
}

- (void)links_recheck {
    ListViewHost host(self);
    _links.recheck(host, _edit);
}

- (void)links_setCursor:(NSCursor *)cursor {
    [cursor set];
}

// What the window hits is the view, or something in it. With no window there is nothing above it.
- (BOOL)links_isHitAt:(NSPoint)inWindow {
    NSView *content = self.window.contentView;
    if (!content) return YES;
    NSView *hit = [content hitTest:[content.superview convertPoint:inWindow fromView:nil]];
    return hit == self || [hit isDescendantOf:self];
}

#pragma mark - Clicks

- (void)links_pressedAt:(NSPoint)inWindow {
    ListViewHost host(self);
    _links.press(host, jl::point(inWindow));
}

- (void)links_dropPressed {
    _links.dropPressed(_edit);
}

- (void)links_dragBegan {
    ListViewHost host(self);
    _links.dragBegan(host, _edit);
}

- (void)links_mouseUp:(NSEvent *)event {
    ListViewHost host(self);
    _links.release(host, _edit, jl::point(event.locationInWindow), jl::pointer(event, self), event.timestamp);
}

- (BOOL)links_waiting {
    return _links.waiting(_edit);
}

- (void)links_cancelPending {
    ListViewHost host(self);
    _links.cancel(host, _edit);
}

- (void)links_tracksMayHaveChanged {
    ListViewHost host(self);
    _links.tracksMayHaveChanged(host, _edit);
}

- (void)pendingLinkSawEvent:(NSEvent *)event {
    const std::optional<BrowserLinks::InputEvent> what = inputEvent(event.type);
    if (!what) return;
    ListViewHost host(self);
    _links.sawEvent(host, _edit, *what, jl::modifiers(event.modifierFlags));
}

- (void)links_scrolled:(NSEvent *)event {
    ListViewHost host(self);
    _links.sawWheel(host, _edit, {.dx = -event.scrollingDeltaX, .dy = -event.scrollingDeltaY,
                                  .precise = static_cast<bool>(event.hasPreciseScrollingDeltas)});
}

- (void)firePendingLinkAt:(NSTimeInterval)now {
    ListViewHost host(self);
    _links.timerFired(host, _edit, now);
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

#pragma mark - The timer and the monitor

// In the common modes: a menu tracking its items must not hold it back, as opening the menu has cancelled the wait.
- (void)links_startTimer:(NSTimeInterval)seconds {
    [_links.timer invalidate];
    __weak SimPlaylistView *weakSelf = self;
    _links.timer = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *timer) {
        [weakSelf firePendingLinkAt:NSProcessInfo.processInfo.systemUptime];
    }];
    [NSRunLoop.mainRunLoop addTimer:_links.timer forMode:NSRunLoopCommonModes];
}

- (void)links_stopTimer {
    [_links.timer invalidate];
    _links.timer = nil;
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

- (void)links_stopWatching {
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

@end
