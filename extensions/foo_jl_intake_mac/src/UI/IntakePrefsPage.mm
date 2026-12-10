//
//  IntakePrefsPage.mm
//  foo_jl_intake
//
//  See IntakePrefsPage.h.
//

#import "IntakePrefsPage.h"

#import "../../../../shared/PreferencesCommon.h"

#include "../Core/IntakeLog.h"

#include <algorithm>
#include <cmath>

using namespace intake::prefs_layout;

namespace {

constexpr CGFloat kTitleY = kMargin;     // as SimPlaylist's and foobar2000's own pages
constexpr CGFloat kIntroGap = 4;         // the title's bottom to the intro's top
constexpr CGFloat kIntroBelow = kCardGap;  // the intro's bottom to the first cards
// A walk along nextKeyView stops after this many views even without a repeat.
constexpr NSUInteger kMaxKeyViewWalk = 100000;

// The key view loop hold's debug lines (the UAT kit greps them).
constexpr const char *kLogLeftGaveBack =
    "prefs: page left the window; key view loop recalculation given back to the window";
constexpr const char *kLogLeftNoHold = "prefs: page left the window; no key view loop hold to give back";
constexpr const char *kLogHiddenGaveBack = "prefs: page hidden; key view loop recalculation given back to the window";
constexpr const char *kLogHiddenNoHold = "prefs: page hidden; no key view loop hold to give back";
constexpr const char *kLogShownAgain = "prefs: page shown again; key view loop joined";

BOOL InsideRoot(NSView *view, NSView *root) {
    return view == root || [view isDescendantOf:root];
}

// The host's view after the page: the first view outside `root` reached from
// it along nextKeyView; nil when the walk stays inside (or ends, or repeats).
NSView *HostViewAfter(NSView *root) {
    NSHashTable<NSView *> *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality |
                                                                    NSPointerFunctionsStrongMemory];
    NSView *view = root.nextKeyView;
    for (NSUInteger steps = 0; view != nil && steps < kMaxKeyViewWalk && ![seen containsObject:view]; steps++) {
        if (!InsideRoot(view, root)) return view;
        [seen addObject:view];
        view = view.nextKeyView;
    }
    return nil;
}

// The host's view before the page: walking on from `after` (outside root),
// the last view outside root before the loop comes back into it; nil when it
// does not come back.
NSView *HostViewBefore(NSView *root, NSView *after) {
    NSHashTable<NSView *> *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality |
                                                                    NSPointerFunctionsStrongMemory];
    NSView *previous = after;
    [seen addObject:after];
    NSView *view = after.nextKeyView;
    for (NSUInteger steps = 0; view != nil && steps < kMaxKeyViewWalk && ![seen containsObject:view]; steps++) {
        if (InsideRoot(view, root)) return previous;
        [seen addObject:view];
        previous = view;
        view = view.nextKeyView;
    }
    return nil;
}

}  // namespace

@implementation IntakePrefsPageView {
    NSTextField *_titleLabel;
    IntakePrefsCardLabel *_intro;
    NSButton *_infoButton;
    NSArray<IntakePrefsCard *> *_cards;
    NSArray<NSView *> *_keyOrder;
    int _columns;
    BOOL _placing;   // inside placeCards: its own label changes are already measured
    BOOL _inLayout;  // inside -layout
}

- (instancetype)initWithTitle:(NSString *)title
                        intro:(NSString *)intro
                        cards:(NSArray<IntakePrefsCard *> *)cards
                   infoTarget:(id)target
                   infoAction:(SEL)action {
    self = [super initWithFrame:NSMakeRect(0, 0, pageWidth(kMinColumns), 600)];
    if (!self) return nil;
    NSParameterAssert(cards.count == kCardCount);
    _cards = [cards copy];
    // Its frame is placeCards': no autoresizing, no constraints to the clip
    // view, so the page's size never reaches the host's layout.
    self.autoresizingMask = NSViewNotSizable;
    for (IntakePrefsCard *card in _cards) [self addSubview:card.box];

    _titleLabel = JLCreatePreferencesTitle(title);
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_titleLabel];
    _intro = [IntakePrefsCardLabel labelWithText:intro wrapWidth:pageWidth(kMinColumns) - 2 * kMargin];
    _intro.selectable = NO;
    [self addSubview:_intro];
    [NSLayoutConstraint activateConstraints:@[
        [_titleLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:kTitleY],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kMargin],
        [_intro.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:kIntroGap],
        [_intro.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kMargin],
    ]];
    // Pinned to the page's trailing edge: it moves with every page width.
    _infoButton = JLAddPreferencesInfoButton(self, _titleLabel, target, action);
    // Placed at the first fit (the scroll view's), or at the first layout
    // pass at one column.
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSTextField *)titleLabel {
    return _titleLabel;
}

- (IntakePrefsCardLabel *)intro {
    return _intro;
}

- (NSButton *)infoButton {
    return _infoButton;
}

- (NSArray<IntakePrefsCard *> *)cards {
    return _cards;
}

- (int)columns {
    return _columns;
}

// The title and the intro at their intrinsic heights, as their constraints
// place them, then the gap.
- (CGFloat)cardsTop {
    const CGFloat title = std::ceil(_titleLabel.intrinsicContentSize.height);
    const CGFloat intro = std::ceil(_intro.intrinsicContentSize.height);
    return kTitleY + title + kIntroGap + intro + kIntroBelow;
}

#pragma mark - Columns and placing

- (BOOL)fitToUsableWidth:(CGFloat)usable {
    const int columns = columnsForWidth(usable, _columns);
    if (columns == _columns) return NO;
    [self showColumns:columns];
    return YES;
}

- (void)showColumns:(int)columns {
    _columns = std::clamp(columns, kMinColumns, kMaxColumns);
    [self placeCards];
}

- (void)placeCards {
    if (_placing) return;
    _placing = YES;
    const int columns = std::max(_columns, kMinColumns);

    // What depends on the page's width: the intro's wrap width, card 8's.
    const CGFloat introWidth = pageWidth(columns) - 2 * kMargin;
    if (_intro.wrapWidth != introWidth) _intro.wrapWidth = introWidth;
    IntakePrefsCard *wide = _cards[kIncomeCard];
    const CGFloat wideWidth = wideCardWidth(columns);
    if (wide.width != wideWidth) [wide setWidth:wideWidth];

    CardHeights heights{};
    for (int i = 0; i < kCardCount; i++) heights[i] = [_cards[i] measure];
    const PageLayout layout = cardFrames(heights, columns, self.cardsTop);

    // Whole cards move: the box's origin only, nothing in it is laid out
    // again, and a field editor in it goes along.
    for (int i = 0; i < kCardCount; i++) {
        const NSPoint origin = NSMakePoint(layout.cards[i].x, layout.cards[i].y);
        NSBox *box = _cards[i].box;
        if (!NSEqualPoints(box.frame.origin, origin)) [box setFrameOrigin:origin];
    }
    const NSSize size = NSMakeSize(layout.width, layout.height);
    if (!NSEqualSizes(self.frame.size, size)) {
        [self setFrameSize:size];
        // The title row's constraints follow the new width; inside -layout
        // the rest of the pass does that.
        if (!_inLayout) self.needsLayout = YES;
    }
    _placing = NO;
}

// The one reflow trigger: a card label's text, font or wrap width changed,
// or a disclosure opened or closed.
- (void)prefsCardLabelDidChange:(nullable NSTextField *)label {
    if (_placing || _inLayout) return;
    self.needsLayout = YES;
}

- (void)layout {
    _inLayout = YES;
    [self placeCards];
    [super layout];
    _inLayout = NO;
}

#pragma mark - Keyboard

- (void)chainKeyViews:(NSArray<NSView *> *)order {
    _keyOrder = [order copy];
    const NSUInteger count = order.count;
    for (NSUInteger i = 0; i < count; i++) order[i].nextKeyView = order[(i + 1) % count];
}

- (NSArray<NSView *> *)keyOrder {
    return _keyOrder ?: @[];
}

- (NSInteger)cardIndexOfView:(NSView *)view {
    for (NSUInteger i = 0; i < _cards.count; i++) {
        NSBox *box = _cards[i].box;
        if (view == box || [view isDescendantOf:box]) return (NSInteger)i;
    }
    return -1;
}

@end

@implementation IntakePrefsScrollView {
    // The window whose key view loop recalculation joinWindowKeyViewLoop
    // turned off (the hold); releaseKeyViewLoopHold turns it on again when
    // the scroll view leaves that window or is hidden.
    __weak NSWindow *_heldWindow;
    // AppKit's unhide came while the scroll view was being moved out of a
    // hidden view (see viewDidUnhide); viewDidMoveToWindow, at the end of
    // that move, joins if the view is then shown in a window.
    BOOL _unhiddenDuringMove;
}

- (instancetype)initWithPage:(IntakePrefsPageView *)page {
    // Two columns at the first fit, until the host sets the frame.
    const CGFloat width = pageWidth(2) + kColumnHysteresis + IntakePrefsLegacyScrollerWidth();
    self = [super initWithFrame:NSMakeRect(0, 0, width, 600)];
    if (!self) return nil;
    self.hasVerticalScroller = YES;
    self.hasHorizontalScroller = YES;  // a pane narrower than one column scrolls sideways
    self.autohidesScrollers = YES;
    self.borderType = NSNoBorder;
    self.drawsBackground = NO;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;  // fill the host's area
    self.documentView = page;
    [self fitPage];
    return self;
}

// Both setters, so no call order of AppKit's is assumed: the second finds
// the count unchanged and does nothing.
- (void)setFrame:(NSRect)frame {
    [super setFrame:frame];
    [self fitPage];
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self fitPage];
}

- (void)fitPage {
    if (![self.documentView isKindOfClass:[IntakePrefsPageView class]]) return;
    [(IntakePrefsPageView *)self.documentView fitToUsableWidth:NSWidth(self.frame) - IntakePrefsLegacyScrollerWidth()];
}

#pragma mark - Keyboard

- (void)joinWindowKeyViewLoop {
    // Not while the page is hidden: no hold while it is not shown;
    // viewDidUnhide joins when it is shown again.
    if (self.isHiddenOrHasHiddenAncestor) return;
    if (![self.documentView isKindOfClass:[IntakePrefsPageView class]]) return;
    IntakePrefsPageView *page = self.documentView;
    NSArray<NSView *> *order = page.keyOrder;
    if (order.count == 0) return;

    // 1. The window's own recalculation, now, then held off while the page
    // is shown in it. Without the hold, the next view added anywhere in the
    // window (a table reload adds rows) replaces the order again at the next
    // Tab. Held already (a second join): the window's flag is NO, so neither
    // runs again, and step 2 finds the same host views in the earlier join.
    NSWindow *window = self.window;
    if (window != nil && window.autorecalculatesKeyViewLoop) {
        [window recalculateKeyViewLoop];
        window.autorecalculatesKeyViewLoop = NO;
        _heldWindow = window;
    }

    // 2. The host's views around the page, from the window's loop as it is
    // (geometric after a recalculation, the earlier join otherwise).
    NSView *after = HostViewAfter(self);
    NSView *before = after != nil ? HostViewBefore(self, after) : nil;
    if (before == nil) after = nil;  // a host loop that never comes back: stay closed

    // 3. The order, then the join. The order of the links matters: the last
    // link to a view sets its previousKeyView (Shift-Tab). The scroll view's
    // own link (NSScrollView links itself, its clip view, the page, then the
    // first view) comes first, so the closed chain makes the last view the
    // first view's previous, and the host's view before the page replaces it
    // when there is one.
    self.nextKeyView = order.firstObject;
    [page chainKeyViews:order];
    if (after != nil) {
        order.lastObject.nextKeyView = after;
        before.nextKeyView = order.firstObject;
    }
}

// The one release path: the held window's recalculation turned on again and
// the window forgotten. Only a window this view turned off is ever turned on,
// and only once, whichever of the paths below run and in whatever order.
// The loop is recalculated too: views added while the hold was on (a host
// that adds the next page before it hides this one) did not mark it, and a
// hide adds or removes nothing that would. Returns whether there was a hold
// to give back.
- (BOOL)releaseKeyViewLoopHold {
    NSWindow *held = _heldWindow;
    _heldWindow = nil;
    if (held == nil) return NO;
    held.autorecalculatesKeyViewLoop = YES;
    [held recalculateKeyViewLoop];
    return YES;
}

// Leaving the window: its own key view loop setting back, so the next page
// (and the window after this one) gets the host's behaviour. Removing the
// page from a window that recalculates marks its loop for recalculation.
- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    NSWindow *window = self.window;
    const BOOL leaving = window != nil && window != newWindow;
    NSWindow *held = _heldWindow;
    const BOOL gaveBack = held != nil && held != newWindow && [self releaseKeyViewLoopHold];
    if (leaving) intake::logDebug(gaveBack ? kLogLeftGaveBack : kLogLeftNoHold);
    [super viewWillMoveToWindow:newWindow];
}

// Hidden (itself or a view around it, as a host may hide the page it no
// longer shows instead of removing it): the setting back as on leaving, so
// the pages shown meanwhile get the host's behaviour.
- (void)viewDidHide {
    [super viewDidHide];
    if (self.window == nil) return;
    intake::logDebug([self releaseKeyViewLoopHold] ? kLogHiddenGaveBack : kLogHiddenNoHold);
}

// Shown again: the join is made here. In a window on screen the controller's
// viewWillAppear and viewDidAppear do run for an unhide, but before this,
// while the scroll view still reads as hidden, so their joins do nothing
// (and in a window never ordered in they do not run at all). Moved out of a
// hidden view, AppKit sends this while the view is still in the window and
// its superview still hidden, before the move's viewWillMoveToWindow:; where
// the view ends up is known only at viewDidMoveToWindow, which joins then.
- (void)viewDidUnhide {
    [super viewDidUnhide];
    if (self.window == nil || self.isHiddenOrHasHiddenAncestor) return;
    if (self.superview != nil && self.superview.isHiddenOrHasHiddenAncestor) {
        _unhiddenDuringMove = YES;
        return;
    }
    [self joinWindowKeyViewLoop];
    intake::logDebug(kLogShownAgain);
}

// The end of a move (into another view of the same window too): after an
// unhide during the move, shown again when the view is now in a window and
// not hidden. Not viewDidMoveToSuperview: AppKit sends it before
// viewWillMoveToWindow:, with the old window still set (removed, or moved to
// another window).
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    const BOOL unhidden = _unhiddenDuringMove;
    _unhiddenDuringMove = NO;
    if (!unhidden || self.window == nil || self.isHiddenOrHasHiddenAncestor) return;
    [self joinWindowKeyViewLoop];
    intake::logDebug(kLogShownAgain);
}

@end
