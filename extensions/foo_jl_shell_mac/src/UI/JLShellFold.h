//
//  JLShellFold.h
//  foo_jl_shell
//
//  A column that folds a bottom part open below its top part (window mode):
//  the content column's visualisation pane (UI/JLShellColumn.h) and, from
//  P12, the sidebar's and inspector's drawers. The two parts sit in a
//  horizontal NSSplitViewController whose divider is an 8 pt gap that drags
//  (JLShellGapSplitView). Sizes in core/shell/ShellGeometry.h: the top at least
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
//  A column may hold Playback Controls' footer (P13b, Waveform on top;
//  UI/JLShellTransport.h): a band pinned to the column's bottom, 76 pt
//  tall, with the split kGap above it. Every height above is the split's,
//  so a bottom part opens above the footer and the controls stay at the
//  very bottom, folded or open.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A borderless 28 x 24 toggle with a symbol for its destination. Its
/// frame is its alignment rect. A right-click, or
/// VoiceOver's show menu, gives the shell menu, or the pane menu when
/// offersPaneMenu is set.
@interface JLShellFoldToggle : NSButton
@property (nonatomic) BOOL offersPaneMenu;
- (void)useSymbol:(NSString*)name;
@end

@class JLShellBandViewController;

@interface JLShellFoldViewController : NSViewController
/// `openKey` and `heightKey` are state keys (core/shell/ShellSettings.h): the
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

/// Before a hidden column is shown again (a side uncollapsed), or before
/// the column changes height (a band or the footer comes or goes): an open
/// bottom gets the minimums an open would give it in a column `column`
/// tall, less the footer's 84 pt when `footer` (core/shell/ShellGeometry.h,
/// foldHeight), lowered under 288 as above; so the change never grows the
/// window, and AppKit then shares the column out as on a window resize. A
/// folded or not yet prepared bottom needs nothing (prepareFold sizes it).
- (void)fitOpenFoldToColumn:(CGFloat)column footer:(BOOL)footer;
/// The same, with the footer the column holds now.
- (void)fitOpenFoldToColumn:(CGFloat)column;

/// Playback Controls' footer, or nil (P13b).
@property (nonatomic, readonly, strong, nullable) JLShellBandViewController* footerBand;
/// Sets the footer. A band first fits an open bottom to `column`, the
/// height the column is about to have (0 skips it; the split's own height
/// may still be the old one), less the footer; then the band is added as a
/// child, its view pinned to the column's bottom and the split ended kGap
/// above it. nil takes the band's view out first, then gives the split the
/// column's full height. The caller owns which column holds it (one at a
/// time). Loads the view.
- (void)setFooterBand:(nullable JLShellBandViewController*)band column:(CGFloat)column;
/// kColumnFooterReserve (84) while a footer is held, otherwise 0.
@property (nonatomic, readonly) CGFloat footerReserve;

/// Folds the bottom open or shut. With no bottom item it flips the wanted
/// state (foldWillOpen, the open key, the toggle, foldDidChange) and folds
/// nothing: the column's overlay with no pane elements (P12-5).
- (IBAction)toggleFold:(nullable id)sender;

/// Opens or folds the bottom as the toggle would, but the open key isn't
/// written: the state follows something else (the content page, S2). The
/// log line ends with `reason` in parentheses. No change when the wanted
/// state is already `open`; before the bottom is sized only the wanted
/// state changes, and prepareFold applies it.
- (void)setOpen:(BOOL)open reason:(nullable NSString*)reason;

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
