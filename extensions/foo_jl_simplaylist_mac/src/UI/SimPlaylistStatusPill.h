//
//  SimPlaylistStatusPill.h
//  foo_simplaylist_mac
//
//  The status pill (p9s-design section 4, S4, with correction C3): another component's one line of status in a small
//  capsule at a playlist panel's bottom right. It floats over the list as a sibling of the scroll view in the panel's
//  root, so nothing moves. A click opens its popover (SimPlaylistStatusPopover.h), which lists that component's
//  operations. The host (Integration/StatusHost.mm, S5) makes it at the first line a provider shows for a panel (D3),
//  tells it what to show, and hears what the user and AppKit do to it through its delegate; core/simplaylist/StatusLineModel.h
//  decides all of that. With no provider there is no pill, and the panel draws as before.
//
//  SDK-free, as the view is: Scripts/check_sdk_free.sh compiles it alone. Tested window-less by
//  Tests/SimPlaylistStatusPillTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/StatusLineModel.h"
#include "../Core/CoreNames.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistStatusPill;
@class SimPlaylistStatusPopover;

// What the pill tells the host, always on main and synchronously, in the call that caused it. It holds its delegate
// weakly, and nothing in the pill or its popover retains it (C3).
@protocol SimPlaylistStatusPillDelegate <NSObject>
// A click or an accessibility press on the shown pill, in a window, with no popover open. The popover opens right after
// this returns: the host reads its provider's items here (afterPopoverOpened) and passes them to -setPopoverItems:, so
// the popover opens at its size with them. If the popover can't open after all, statusPillPopoverDidClose: follows.
- (void)statusPillWillOpenPopover:(SimPlaylistStatusPill *)pill;
// The popover closed, whoever closed it: an outside click or Escape, -closePopover, -hidePill, the pill hiding itself
// because the clip has no room for it, or the panel going away. Once for each open.
- (void)statusPillPopoverDidClose:(SimPlaylistStatusPill *)pill;
// The pill's panel went away (C3): an ancestor of the shown pill was hidden, or the pill is leaving its window. Sent
// before the pill closes its popover, so the host's afterPanelGone still sees it open; once for each time the panel goes
// away. The host queues its recompute (simplaylistStatusPanelsChanged) from here.
- (void)statusPillPanelDidGoAway:(SimPlaylistStatusPill *)pill;
@end

@interface SimPlaylistStatusPill : NSView

// A hidden pill above scrollView in its superview, the panel's root, at the clip's bottom right, kept there through the
// clip's frame changes and the system's scroller style changes. Wheel events and drags that reach it go to playlistView,
// whose dragged types it registers. Nil when scrollView has no superview.
+ (nullable instancetype)pillAboveScrollView:(NSScrollView *)scrollView forwardingTo:(NSView *)playlistView;

- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, weak, nullable) id<SimPlaylistStatusPillDelegate> delegate;

// Shows line, dimmed when stale (D9). Asks for a redraw only when the line or the stale flag changed, or the width did
// (D5). The pill stays hidden while the clip has no room for it (pillFrame), and any hide of the pill closes an open
// popover (C3).
- (void)showLine:(const simplaylist::status::Line &)line stale:(BOOL)stale;
// Hides the pill, closing its popover first if it is open. The line is kept, so the same line shown again draws nothing
// new.
- (void)hidePill;
// Whether a line is being shown (-showLine:stale: since the last -hidePill), and which.
@property (nonatomic, readonly) BOOL showsLine;
- (simplaylist::status::Line)line;
@property (nonatomic, readonly) BOOL stale;

// The popover: opened by a click or an accessibility press (statusPillWillOpenPopover: first), closed by the host, by
// the pill hiding (no line, or no room), by the pill's panel going away, or by AppKit (transient: at any press outside it, so a click on the pill while it is open
// closes it, and that click doesn't open it again). The rows come from -setPopoverItems:, on every read tick while it
// is open (D9).
- (void)openPopover;
- (void)closePopover;
- (void)setPopoverItems:(const std::vector<simplaylist::status::Item> &)items;
@property (nonatomic, readonly) BOOL popoverShown;
// Made at the first use, with the pill as its delegate. A test sets its own, which opens with no window.
@property (nonatomic, strong, null_resettable) SimPlaylistStatusPopover *popover;

// The width the line wants, before pillFrame's cap: padding, the glyph, the gap, the text and padding; at least room for
// a usable bar when the line has one.
@property (nonatomic, readonly) CGFloat naturalWidth;
// Places the pill again from the clip's frame and the scroller style. Done for the pill by its observers and by
// -showLine:stale:.
- (void)place;

#if SIMPLAYLIST_PROBE
// How many times -drawRect: has run: the probe's status trial (S6) holds the pill's draws to its reads (D5). Probe builds
// only.
@property (nonatomic, readonly) NSUInteger probeStatusDraws;
#endif

@end

// The state's colours, which the pill and the popover's rows draw with: the glyph's (secondary text while queued or
// running, green once succeeded, red once failed), and the bar's fill (the accent colour while queued or running, the
// same green and red once ended). New on each call, so they resolve with the appearance current where they are used.
NSColor *SimPlaylistStatusGlyphColor(simplaylist::status::State state);
NSColor *SimPlaylistStatusBarColor(simplaylist::status::State state);

// A 2-point bar in track: the track in the separator colour, then fraction (0 to 1) of it from the left in the state's
// bar colour, both blended over what is there.
void SimPlaylistStatusDrawBar(NSRect track, double fraction, simplaylist::status::State state);

// Whether point lies in the capsule that fills rect: a rounded rect whose corner radius is half its shorter side.
BOOL SimPlaylistStatusCapsuleContains(NSRect rect, NSPoint point);

NS_ASSUME_NONNULL_END
