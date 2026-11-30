//
//  JLShellFold.h
//  foo_jl_shell
//
//  A column that folds a bottom part open below its top part (window mode):
//  the content column's visualisation pane (UI/JLShellColumn.h) and, from
//  P12, the sidebar's and inspector's drawers. The two parts sit in a
//  horizontal NSSplitViewController whose divider is an 8 pt gap that drags
//  (JLShellGapSplitView). Sizes in Core/ShellGeometry.h: the top at least
//  160 tall (holding 250), the bottom at least 120 (holding 251, so window
//  height changes go to the top).
//
//  A toggle folds the bottom open or shut, animated unless Reduce Motion is
//  on. Folded means collapsed, not destroyed: what the bottom has created
//  stays in the window, hidden, so it pauses and keeps its state. The
//  subclass decides when its contents are created: the pane creates its
//  visualisers with the bottom, so its first open is instant (with versions
//  that keep their stream while hidden); a drawer's
//  lazy pages create the selected tab's element on open (foldWillOpen) and
//  each other tab's on its first selection. The bottom opens at half the
//  column unless its height was dragged; open state and height are
//  remembered under the subclass's keys.
//
//  Opening never changes the window's size (D358): the height is fitted to
//  the column first, and in a column too short for both minimums (under
//  288) the bottom opens at half of it, with both minimums lowered until it
//  folds or the window grows enough for them.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The fold toggle: 28 x 24, borderless, push-on-push-off, the
/// rectangle.bottomhalf.inset.filled symbol (chart.bar, then "Vis", where it
/// is missing). Its frame is its alignment rect. A right-click, or
/// VoiceOver's show menu, gives the shell menu, or the pane menu when
/// offersPaneMenu is set.
@interface JLShellFoldToggle : NSButton
@property (nonatomic) BOOL offersPaneMenu;
@end

@interface JLShellFoldViewController : NSViewController
/// `openKey` and `heightKey` are state keys (Core/ShellSettings.h): the
/// open state is read here, the height whenever the bottom opens. Log lines
/// start with `logName` ("pane: open", "pane height remembered: 300").
- (instancetype)initWithOpenKey:(const char*)openKey
                      heightKey:(const char*)heightKey
                        logName:(NSString*)logName NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle*)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder*)coder NS_UNAVAILABLE;

/// Wanted state: remembered, and what the toggle shows.
@property (nonatomic, readonly, getter=isOpen) BOOL open;
/// A bottom item is in the split.
@property (nonatomic, readonly) BOOL hasBottom;
@property (nonatomic, readonly) JLShellFoldToggle* toggle;
/// The toggle's tooltip while folded and while open.
@property (nonatomic, copy, nullable) NSString* showTip;
@property (nonatomic, copy, nullable) NSString* hideTip;

/// A controller when there is none: added as the bottom item, uncollapsed
/// so its view loads, then collapsed in the same turn; prepared at once if
/// the window point has passed, and it comes back open if it was left open.
/// nil removes the bottom item; tear its contents down first. Replacing an
/// existing bottom is not supported: swap content inside it instead. Before
/// the view loads this does nothing.
- (void)setBottomController:(nullable NSViewController*)bottom;

/// Call once the shell has been in its window for a run loop turn: sizes the
/// bottom to its remembered height (or half the column), fitted to the
/// column, and leaves it open if it was left open, folded otherwise. Waits
/// for the column's first layout with a height if there is none yet. Never
/// loads the view: a column that hasn't loaded finishes when it does.
- (void)prepareFold;

/// Before a hidden column is shown again (a side uncollapsed): an open
/// bottom gets the minimums an open would give it in a column `column`
/// tall (lowered under 288, as above), so showing it never grows the
/// window; AppKit then shares the column out as on a window resize. A
/// folded or not yet prepared bottom needs nothing (prepareFold sizes it).
- (void)fitOpenFoldToColumn:(CGFloat)column;

/// Folds the bottom open or shut. With no bottom item it flips the wanted
/// state (foldWillOpen, the open key, the toggle, foldDidChange) and folds
/// nothing: the column's overlay with no pane elements (P12-5).
- (IBAction)toggleFold:(nullable id)sender;

/// Refreshes the toggle's state, tint and tooltip.
- (void)syncToggle;
@end

/// What a subclass supplies. topController is required; the rest are optional.
@interface JLShellFoldViewController (Subclass)
/// Called once, in viewDidLoad: the top item's controller.
- (NSViewController*)topController;
/// Before every flip to open (a toggle), and in prepare when left open,
/// before the bottom unfolds.
- (void)foldWillOpen;
/// After every flip (open and close), after the bottom is added or removed,
/// and at the end of prepare. Read `open`.
- (void)foldDidChange;
/// The text in parentheses on the prepare log line; none when nil.
- (nullable NSString*)foldLogDetail;
/// Once per controller, on the first fold (prepare left folded, or a toggle close).
- (void)foldDidFirstCollapse;
@end

NS_ASSUME_NONNULL_END
