//
//  SimPlaylistStatusPopover.h
//  foo_simplaylist_mac
//
//  The status pill's popover (p9s-design section 4, S4; D9, D10): the shown provider's operations, in its order, one row
//  each, in a transient popover above the pill. At most 100 rows, the last then reading "and N more"; "No operations to
//  show." with none. Times are absolute ("Started 14:03", "Done 14:05 · 2:10"), so no timer runs. The pill
//  (SimPlaylistStatusPill.h) owns it, and the host refreshes its rows on every read tick while it is open.
//
//  Its rows and where each part of one goes: core/simplaylist/StatusViews.h.
//
//  It retains nothing of the host's or the controller's (C3): its delegate is weak, and its table's data source and
//  delegate are itself.
//
//  SDK-free, as the view is: Scripts/check_sdk_free.sh compiles it alone. Tested window-less by
//  Tests/SimPlaylistStatusPopoverTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/StatusViews.h"
#include "../Core/CoreNames.h"

#include <vector>

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistStatusPopover;

@protocol SimPlaylistStatusPopoverDelegate <NSObject>
// The popover closed, by -close or by AppKit (an outside click, Escape): once for each show.
- (void)statusPopoverDidClose:(SimPlaylistStatusPopover *)popover;
@end

// One row as the popover shows it: an operation's, or a message row ("No operations to show.", "and N more").
@interface SimPlaylistStatusRow : NSObject
@property (nonatomic, readonly) BOOL message;
@property (nonatomic, readonly) simplaylist::status::State state;
@property (nonatomic, readonly, copy) NSString *glyph;     // the state's glyph (UI/IconGlyphs.h); empty for a message
@property (nonatomic, readonly, copy) NSString *title;     // the message, for a message row
@property (nonatomic, readonly, copy) NSString *detail;
@property (nonatomic, readonly, copy) NSString *progress;  // "n/m" when the total is above 0
@property (nonatomic, readonly, copy) NSString *time;      // "Started 14:03", "Done 14:05 · 2:10", or the state word
@property (nonatomic, readonly) double barFraction;        // 0 to 1; below 0 for no bar
// What VoiceOver reads: "title, detail, state, progress, time", each left out when empty, and the time left out when it
// has no clock time (it is the state word again); the message for a message row.
@property (nonatomic, readonly, copy) NSString *accessibilityText;
@end

@interface SimPlaylistStatusPopover : NSObject

@property (nonatomic, weak, nullable) id<SimPlaylistStatusPopoverDelegate> delegate;

// The rows for these items (core/simplaylist/StatusViews.h's listRows), reloaded in place: the table
// keeps its scroll offset. Sizes the popover to them.
- (void)setItems:(const std::vector<simplaylist::status::Item> &)items;
- (void)setListRows:(std::vector<simplaylist::status::ListRow>)rows;   // already worked out
@property (nonatomic, readonly) NSArray<SimPlaylistStatusRow *> *rows;
// 340 points wide; rows x 36 + 12 high, at most 360. With no items, one row's height, for the message.
@property (nonatomic, readonly) NSSize contentSize;

// Opens above view: NO, and nothing shown, when view isn't in a window or is hidden.
- (BOOL)showRelativeToView:(NSView *)view;
- (void)close;
@property (nonatomic, readonly) BOOL shown;

// The clock's locale and time zone (the user's and the system's to start with, and nil puts them back), and the time
// that counts as now for "today", nil for the real time: a test's fixed values.
@property (nonatomic, strong, null_resettable) NSLocale *locale;
@property (nonatomic, strong, null_resettable) NSTimeZone *timeZone;
@property (nonatomic, strong, nullable) NSDate *fixedNow;
// A clock time as a row shows it: the short time, with the short date before it when it isn't today.
- (NSString *)clockText:(int64_t)epochMs;

// The content: a borderless scroll view holding a view-based table with no header and no selection.
@property (nonatomic, readonly) NSScrollView *scrollView;
@property (nonatomic, readonly) NSTableView *tableView;

// What -showRelativeToView: and -close do to the NSPopover itself. A test's subclass replaces them, as with no window
// there is nothing to show one in; the rest (the open flag, the delegate's one close a show) stays this class's.
- (BOOL)canPresentRelativeToView:(NSView *)view;
- (void)presentRelativeToView:(NSView *)view;
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
