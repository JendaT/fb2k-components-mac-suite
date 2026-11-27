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
//  wrap width changes (IntakePrefsReflowing); the page marks itself
//  needsLayout, and its layout pass measures every card, places the cards
//  and resizes the page (and so the scroll range). Frames are set only when
//  they differ, and calls during the page's own placing are ignored, so a
//  layout pass never asks for another.
//
//  Tab order: chainKeyViews: links the given views once, in the given order,
//  and closes the loop; nothing here rebuilds it (a rebuild would undo the
//  controller's join to the host's key view loop).
//
//  No SDK: AppKit only. Tested offscreen by Tests/IntakePrefsPageTests.mm.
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

// Links `order` (each view's nextKeyView the next one, the last's the first).
// Called once, after the page is built.
- (void)chainKeyViews:(NSArray<NSView *> *)order;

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

@end

NS_ASSUME_NONNULL_END
