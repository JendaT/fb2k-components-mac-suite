//
//  IntakePrefsPage.h
//  foo_jl_intake
//
//  The Tools > Intake preferences page's document view and scroll view (the
//  suite's card design, as SimPlaylist's page: SimPlaylistPrefsPage.mm's
//  SimPlaylistPrefsScrollView and showColumns). The controller builds the
//  eight cards (UI/IntakePrefsCards.h); this places them.
//
//  The page (IntakePrefsPageView):
//   - flipped, placed with frames: its own frame is set here (autoresizing
//     mask 0), and it has no constraints to the clip view or the scroll view,
//     so nothing in it reaches the preferences host's layout;
//   - the title row: the title (15 pt) at (20, 20), the info button (?) at
//     the page's top-right (JLAddPreferencesInfoButton: pinned to the page's
//     trailing edge, so it follows every page width), the intro under the
//     title wrapping at the page's width less the margins (at one column it
//     may take two lines; the cards start under it);
//   - the cards: each card's box at the frame Core/IntakePrefsLayout.h gives
//     for the current column count (1 to 3), card 8 302 or 620 wide; the page
//     as wide as its columns and as tall as card 8 plus the margin.
//
//  Columns: the scroll view (IntakePrefsScrollView) fits the page whenever
//  its frame is set (both setters: the host sets it before adding it to the
//  pane, window resizes set it). The count comes from the scroll view's width
//  less a legacy vertical scroller (columnsForWidth, 16 pt hysteresis). A new
//  count moves whole cards (their boxes' origins only) and resizes card 8
//  (re-measured, never built again), so a field being edited keeps its text
//  and its field editor, and the Tab order is not touched.
//
//  Reflow, one trigger: a card label tells the page when its text, font or
//  wrap width changes, and a disclosure when it opens or closes
//  (IntakePrefsReflowing); the page marks itself
//  needsLayout, and its layout pass measures every card, places the cards
//  and resizes the page (and so the scroll range). Frames are set only when
//  they differ, and calls during the page's own placing are ignored, so a
//  layout pass never asks for another.
//
//  Tab order: chainKeyViews: links the given views once, in the given order,
//  and closes the loop; a column switch or a reflow never touches it. The
//  scroll view's joinWindowKeyViewLoop puts that order into the window's
//  loop, and keeps it there while the page is shown: until the scroll view
//  leaves the window or is hidden (itself or a view around it), and again
//  when it is shown after a hide (unhidden, or moved out of a hidden view).
//
//  Why it needs keeping: foobar2000's Preferences window computes its key
//  view loop itself. Its nib (FB2KPreferencesDialog.nib) sets
//  autorecalculatesKeyViewLoop (NSWTFlags bit 0x800, checked against XIBs
//  compiled both ways) and no initialFirstResponder, and its code never
//  touches the loop (the binary's only key view selector is
//  makeFirstResponder:). So AppKit replaces every nextKeyView in the window
//  with a geometric order: once when the window is first shown (between
//  viewWillAppear and viewDidAppear), and, after any view is added to or
//  removed from the window (the page itself when the host shows it, the
//  income table's rows on every reload, ...), again at the next Tab
//  (selectNextKeyView:, selectKeyViewFollowingView:). The old one-column
//  page's geometric order was its intended one (each field left of its
//  Browse); the cards' is not (Browse sits on the heading row above its
//  field, columns are read across), so the first Tab went from the info
//  button to the CLI's Browse instead of the CLI field.
//  joinWindowKeyViewLoop therefore lets the window compute its loop with the
//  page in place, finds the host's views around the page in it, links the
//  page's order between them, and turns the window's recalculation off (the
//  hold) while the page is shown. Whether foobar2000 removes the page it no
//  longer shows or only hides it is not known, so the hold is given back
//  (the window's own setting put back, so other pages get the host's
//  behaviour) either way: when the scroll view leaves the window
//  (viewWillMoveToWindow:) and when it is hidden, itself or through a view
//  around it (viewDidHide). viewDidUnhide joins again. In a window on
//  screen, the controller's viewWillDisappear and viewDidDisappear run on a
//  hide and its viewWillAppear and viewDidAppear on an unhide, but those
//  come before the scroll view's viewDidHide or viewDidUnhide, while it
//  still reads as shown or hidden as before; so their joins on an unhide do
//  nothing, and the join that counts is viewDidUnhide's (in a window never
//  ordered in, as in the tests, the controller's callbacks do not run).
//  Moved out of a hidden view into a shown one (in the same window or
//  another), AppKit sends viewDidUnhide early, still inside the hidden view;
//  viewDidMoveToWindow joins at the end of that move. One release path, so
//  the setting is given back once, and only to a window the scroll view
//  turned off. Each of these, in a window, writes one debug line ("prefs:
//  page left the window; ...", "prefs: page hidden; ...", "prefs: page shown
//  again; key view loop joined"). Views added while the hold is on are not
//  marked for the window's recalculation (a page the host adds before it
//  hides this one), and a hide adds or removes nothing, so giving the hold
//  back also recalculates the loop. Tested offscreen by
//  Tests/IntakePrefsPageTests.mm (testKeyLoopInTheWindow and the testKeyLoop
//  tests after it: hidden, leaving, both, moved out of a hidden view, a join
//  while hidden, a page added before the hide).
//
//  No SDK: AppKit, and Core/IntakeLog.h for the debug lines. Tested
//  offscreen by Tests/IntakePrefsPageTests.mm.
//

#pragma once

#import <Cocoa/Cocoa.h>

#import "IntakePrefsCards.h"

NS_ASSUME_NONNULL_BEGIN

@interface IntakePrefsPageView : NSView <IntakePrefsReflowing>

// cards: the page's kCardCount cards in card order (card 8, the wide one,
// last); their boxes become the page's subviews. infoTarget/infoAction: the
// (?) button's.
- (instancetype)initWithTitle:(NSString *)title
                        intro:(NSString *)intro
                        cards:(NSArray<IntakePrefsCard *> *)cards
                   infoTarget:(nullable id)target
                   infoAction:(nullable SEL)action NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

@property (nonatomic, readonly) NSTextField *titleLabel;
@property (nonatomic, readonly) IntakePrefsCardLabel *intro;
@property (nonatomic, readonly) NSButton *infoButton;
@property (nonatomic, readonly) NSArray<IntakePrefsCard *> *cards;

// The column count shown (1 to 3); 0 until the first fit.
@property (nonatomic, readonly) int columns;

// Where the column cards start: under the intro.
@property (nonatomic, readonly) CGFloat cardsTop;

// The columns for a page that may be `usable` wide (columnsForWidth from the
// current count); a new count is shown at once. Returns whether it changed.
- (BOOL)fitToUsableWidth:(CGFloat)usable;

// Shows `columns` (clamped to 1-3): card 8's width, then placeCards.
- (void)showColumns:(int)columns;

// Measures every card and places it for the current count; resizes the page.
// The layout pass runs it; frames change only when they differ.
- (void)placeCards;

// Links `order` (each view's nextKeyView the next one, the last's the first)
// and keeps it as keyOrder. Called once, after the page is built; the scroll
// view's joinWindowKeyViewLoop links it again.
- (void)chainKeyViews:(NSArray<NSView *> *)order;

// The order chainKeyViews: was given (empty before).
@property (nonatomic, readonly, copy) NSArray<NSView *> *keyOrder;

// The index of the card whose box holds `view` (card number - 1), or -1.
- (NSInteger)cardIndexOfView:(NSView *)view;

@end

// The scroll view around the page: fills the host's area, fits the page's
// columns to its width whenever its frame is set.
@interface IntakePrefsScrollView : NSScrollView

// A scroll view wide enough for two columns (until the host sets its
// frame), the page its document view, fitted once.
- (instancetype)initWithPage:(IntakePrefsPageView *)page;

// Fits the page's columns to the frame's width less a legacy scroller.
- (void)fitPage;

// Puts the page's keyOrder into the window's key view loop (see above), for
// the controller's viewWillAppear and viewDidAppear and the scroll view's
// viewDidUnhide (or viewDidMoveToWindow after a move out of a hidden view);
// any number of calls, with the same result:
//  0. While the scroll view is hidden or has a hidden ancestor, nothing: no
//     hold is taken for a page that is not shown (viewDidUnhide joins later).
//  1. A window that recalculates its loop by itself
//     (autorecalculatesKeyViewLoop) recalculates it now, with the page in
//     place, so the host's views link to the page as the window would link
//     them at the next Tab; then its recalculation is held off
//     (autorecalculatesKeyViewLoop NO) until the scroll view leaves that
//     window or is hidden, which puts YES back (once). A window that does
//     not is left alone, and never set to YES. Held already (a second
//     join), the window's loop is not recalculated again, and steps 2 and 3
//     find and set the same links.
//  2. From the window's loop as it is: the host's view after the page (the
//     first view outside the scroll view reached from it) and before it (the
//     last view outside it, walking on from that one, before the loop comes
//     back in). Both walks are bounded and stop at a view seen before.
//  3. The page's order linked again (closed), the scroll view entering it at
//     the first view; with a host view after and before the page, the last
//     view's next is the one after, and the one before's next is the first
//     view (set last, so it is also the first view's previous): Tab leaves
//     after the last view and comes back at the first, Shift-Tab leaves
//     before the first and comes back at the last. Otherwise (no window, no
//     host loop, or one that never comes back to the page) the loop stays
//     closed inside the page.
- (void)joinWindowKeyViewLoop;

@end

NS_ASSUME_NONNULL_END
