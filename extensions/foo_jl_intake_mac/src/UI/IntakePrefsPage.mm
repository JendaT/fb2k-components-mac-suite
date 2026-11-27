//
//  IntakePrefsPage.mm
//  foo_jl_intake
//
//  See IntakePrefsPage.h.
//

#import "IntakePrefsPage.h"

#import "../../../../shared/PreferencesCommon.h"

#include <algorithm>
#include <cmath>

using namespace intake::prefs_layout;

namespace {

constexpr CGFloat kTitleY = kMargin;     // as SimPlaylist's and foobar2000's own pages
constexpr CGFloat kIntroGap = 4;         // the title's bottom to the intro's top
constexpr CGFloat kIntroBelow = kCardGap;  // the intro's bottom to the first cards

}  // namespace

@implementation IntakePrefsPageView {
    NSTextField *_titleLabel;
    IntakePrefsCardLabel *_intro;
    NSButton *_infoButton;
    NSArray<IntakePrefsCard *> *_cards;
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

// The one reflow trigger: a card label's text, font or wrap width changed.
- (void)prefsCardLabelDidChange:(NSTextField *)label {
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
    const NSUInteger count = order.count;
    for (NSUInteger i = 0; i < count; i++) order[i].nextKeyView = order[(i + 1) % count];
}

- (NSInteger)cardIndexOfView:(NSView *)view {
    for (NSUInteger i = 0; i < _cards.count; i++) {
        NSBox *box = _cards[i].box;
        if (view == box || [view isDescendantOf:box]) return (NSInteger)i;
    }
    return -1;
}

@end

@implementation IntakePrefsScrollView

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

@end
