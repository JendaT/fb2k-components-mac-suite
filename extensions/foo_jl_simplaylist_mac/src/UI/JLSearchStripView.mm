//
//  JLSearchStripView.mm
//  foo_simplaylist_mac
//

#import "JLSearchStripView.h"

#include <cmath>

namespace {

constexpr CGFloat kLineHeight = 20;
constexpr CGFloat kPadding = 4;  // above the first line and below the last
constexpr CGFloat kSideInset = 12;
constexpr CGFloat kGap = 6;
constexpr CGFloat kSpinnerSize = 14;
constexpr CGFloat kButtonRowHeight = 24;  // a prompt's buttons, under its text
constexpr CGFloat kPromptTextGap = 2;     // between a prompt's text and its buttons

NSFont *stripFont() {
    return [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
}

}  // namespace

@implementation JLSearchStripLine

+ (instancetype)lineWithText:(NSString *)text action:(NSString *)actionTitle tag:(NSInteger)tag {
    JLSearchStripLine *line = [[JLSearchStripLine alloc] init];
    line.text = text ?: @"";
    line.actionTitle = actionTitle.length > 0 ? actionTitle : nil;
    line.tag = tag;
    return line;
}

+ (instancetype)promptWithText:(NSString *)text
                        action:(NSString *)actionTitle
                           tag:(NSInteger)tag
                  secondAction:(NSString *)secondTitle
                     secondTag:(NSInteger)secondTag {
    JLSearchStripLine *line = [self lineWithText:text action:actionTitle tag:tag];
    line.secondActionTitle = secondTitle.length > 0 ? secondTitle : nil;
    line.secondTag = secondTag;
    line.prompt = YES;
    return line;
}

@end

@implementation JLSearchStripView {
    NSArray<JLSearchStripLine *> *_lines;
    NSMutableArray<NSTextField *> *_labels;
    NSMutableArray<NSButton *> *_buttons;        // one per line, hidden when the line has none
    NSMutableArray<NSButton *> *_secondButtons;  // one per line, hidden unless a prompt has a second
    NSProgressIndicator *_spinner;
    BOOL _spinning;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _lines = @[];
        _labels = [NSMutableArray array];
        _buttons = [NSMutableArray array];
        _secondButtons = [NSMutableArray array];
        _spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, kSpinnerSize, kSpinnerSize)];
        _spinner.style = NSProgressIndicatorStyleSpinning;
        _spinner.controlSize = NSControlSizeSmall;
        _spinner.displayedWhenStopped = NO;
        [self addSubview:_spinner];
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSArray<JLSearchStripLine *> *)lines {
    return _lines;
}

- (NSButton *)makeButton {
    NSButton *button = [NSButton buttonWithTitle:@"" target:self action:@selector(buttonClicked:)];
    button.bezelStyle = NSBezelStyleInline;
    button.controlSize = NSControlSizeSmall;
    button.font = stripFont();
    [self addSubview:button];
    return button;
}

- (void)setLines:(NSArray<JLSearchStripLine *> *)lines {
    _lines = [lines copy] ?: @[];
    while (_labels.count < _lines.count) {
        NSTextField *label = [NSTextField labelWithString:@""];
        label.font = stripFont();
        label.textColor = [NSColor secondaryLabelColor];
        [self addSubview:label];
        [_labels addObject:label];
        [_buttons addObject:[self makeButton]];
        [_secondButtons addObject:[self makeButton]];
    }
    for (NSUInteger i = 0; i < _labels.count; i++) {
        const BOOL used = i < _lines.count;
        JLSearchStripLine *line = used ? _lines[i] : nil;
        NSTextField *label = _labels[i];
        label.stringValue = line.text ?: @"";
        label.hidden = !used;
        label.cell.wraps = line.prompt;
        label.lineBreakMode = line.prompt ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
        label.maximumNumberOfLines = line.prompt ? 0 : 1;
        _buttons[i].title = line.actionTitle ?: @"";
        _buttons[i].tag = line.tag;
        _buttons[i].hidden = !used || line.actionTitle == nil;
        [_buttons[i] sizeToFit];
        _secondButtons[i].title = line.secondActionTitle ?: @"";
        _secondButtons[i].tag = line.secondTag;
        _secondButtons[i].hidden = !used || !line.prompt || line.secondActionTitle == nil;
        [_secondButtons[i] sizeToFit];
    }
    [self placeLines];
}

- (BOOL)spinning {
    return _spinning;
}

- (void)setSpinning:(BOOL)spinning {
    if (_spinning == spinning) return;
    _spinning = spinning;
    if (spinning) {
        [_spinner startAnimation:nil];
    } else {
        [_spinner stopAnimation:nil];
    }
    [self placeLines];
}

- (void)setShowsBorder:(BOOL)showsBorder {
    _showsBorder = showsBorder;
    self.needsDisplay = YES;
}

// A prompt's text at this strip width, wrapped.
- (CGFloat)promptTextHeight:(NSUInteger)index width:(CGFloat)width {
    const CGFloat textWidth = MAX(1, width - 2 * kSideInset);
    return std::ceil([_labels[index].cell cellSizeForBounds:NSMakeRect(0, 0, textWidth, 10000)].height);
}

- (CGFloat)lineHeight:(NSUInteger)index width:(CGFloat)width {
    if (!_lines[index].prompt) return kLineHeight;
    return [self promptTextHeight:index width:width] + kPromptTextGap + kButtonRowHeight;
}

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    if (_lines.count == 0) return 0;
    CGFloat height = 2 * kPadding;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) height += [self lineHeight:i width:width];
    return height;
}

- (NSArray<NSString *> *)shownTexts {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (JLSearchStripLine *line in _lines) [texts addObject:line.text];
    return texts;
}

- (NSButton *)buttonTitled:(NSString *)title {
    for (NSArray<NSButton *> *list in @[_buttons, _secondButtons]) {
        for (NSButton *button in list) {
            if (!button.hidden && [button.title isEqualToString:title]) return button;
        }
    }
    return nil;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self placeLines];
}

// Places buttons right to left from right, kGap apart; returns where the leftmost begins less kGap.
- (CGFloat)placeButtons:(NSArray<NSButton *> *)buttons right:(CGFloat)right top:(CGFloat)top height:(CGFloat)height {
    for (NSButton *button in buttons) {
        if (button.hidden) continue;
        const NSSize size = button.fittingSize;
        const CGFloat x = MAX(kSideInset, right - size.width);
        button.frame = NSMakeRect(x, top + std::floor((height - size.height) / 2), MIN(size.width, right - x), size.height);
        right = x - kGap;
    }
    return right;
}

// Each line's label from the left, its button after the text at the right; a prompt's text over the whole width and its
// buttons under it at the right; the spinner at the first line's right end.
- (void)placeLines {
    const CGFloat width = self.bounds.size.width;
    const CGFloat spinnerRoom = _spinning ? kSpinnerSize + kGap : 0;
    CGFloat top = kPadding;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) {
        NSTextField *label = _labels[i];
        if (_lines[i].prompt) {
            const CGFloat textHeight = [self promptTextHeight:i width:width];
            label.frame = NSMakeRect(kSideInset, top, MAX(0, width - 2 * kSideInset), textHeight);
            [self placeButtons:@[_buttons[i], _secondButtons[i]]
                         right:width - kSideInset
                           top:top + textHeight + kPromptTextGap
                        height:kButtonRowHeight];
            top += textHeight + kPromptTextGap + kButtonRowHeight;
            continue;
        }
        const CGFloat right = [self placeButtons:@[_buttons[i]]
                                           right:width - kSideInset - (i == 0 ? spinnerRoom : 0)
                                             top:top
                                          height:kLineHeight];
        const CGFloat labelHeight = label.fittingSize.height;
        label.frame = NSMakeRect(kSideInset, top + std::floor((kLineHeight - labelHeight) / 2), MAX(0, right - kSideInset),
                                 labelHeight);
        top += kLineHeight;
    }
    _spinner.frame = NSMakeRect(width - kSideInset - kSpinnerSize, kPadding + std::floor((kLineHeight - kSpinnerSize) / 2),
                                kSpinnerSize, kSpinnerSize);
}

- (void)buttonClicked:(NSButton *)sender {
    if (self.onAction) self.onAction(sender.tag);
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!_showsBorder || _lines.count == 0) return;
    const NSRect bounds = self.bounds;
    [[NSColor separatorColor] setFill];
    NSRectFill(NSIntersectionRect(dirtyRect, NSMakeRect(0, bounds.size.height - 1, bounds.size.width, 1)));
}

@end
