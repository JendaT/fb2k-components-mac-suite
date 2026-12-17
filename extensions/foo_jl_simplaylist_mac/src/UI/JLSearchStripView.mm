//
//  JLSearchStripView.mm
//  foo_simplaylist_mac
//

#import "JLSearchStripView.h"

namespace {

constexpr CGFloat kLineHeight = 20;
constexpr CGFloat kPadding = 4;  // above the first line and below the last
constexpr CGFloat kSideInset = 12;
constexpr CGFloat kGap = 6;
constexpr CGFloat kSpinnerSize = 14;

}  // namespace

@implementation JLSearchStripLine

+ (instancetype)lineWithText:(NSString *)text action:(NSString *)actionTitle tag:(NSInteger)tag {
    JLSearchStripLine *line = [[JLSearchStripLine alloc] init];
    line.text = text ?: @"";
    line.actionTitle = actionTitle.length > 0 ? actionTitle : nil;
    line.tag = tag;
    return line;
}

@end

@implementation JLSearchStripView {
    NSArray<JLSearchStripLine *> *_lines;
    NSMutableArray<NSTextField *> *_labels;
    NSMutableArray<NSButton *> *_buttons;  // NSNull-free: one per line, hidden when the line has none
    NSProgressIndicator *_spinner;
    BOOL _spinning;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _lines = @[];
        _labels = [NSMutableArray array];
        _buttons = [NSMutableArray array];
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

- (void)setLines:(NSArray<JLSearchStripLine *> *)lines {
    _lines = [lines copy] ?: @[];
    while (_labels.count < _lines.count) {
        NSTextField *label = [NSTextField labelWithString:@""];
        label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        label.textColor = [NSColor secondaryLabelColor];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.maximumNumberOfLines = 1;
        [self addSubview:label];
        [_labels addObject:label];
        NSButton *button = [NSButton buttonWithTitle:@"" target:self action:@selector(buttonClicked:)];
        button.bezelStyle = NSBezelStyleInline;
        button.controlSize = NSControlSizeSmall;
        button.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        [self addSubview:button];
        [_buttons addObject:button];
    }
    for (NSUInteger i = 0; i < _labels.count; i++) {
        const BOOL used = i < _lines.count;
        JLSearchStripLine *line = used ? _lines[i] : nil;
        _labels[i].stringValue = line.text ?: @"";
        _labels[i].hidden = !used;
        _buttons[i].title = line.actionTitle ?: @"";
        _buttons[i].tag = line.tag;
        _buttons[i].hidden = !used || line.actionTitle == nil;
        [_buttons[i] sizeToFit];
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

- (CGFloat)preferredHeight {
    return _lines.count == 0 ? 0 : 2 * kPadding + kLineHeight * (CGFloat)_lines.count;
}

- (NSArray<NSString *> *)shownTexts {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (JLSearchStripLine *line in _lines) [texts addObject:line.text];
    return texts;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self placeLines];
}

// Each line's label from the left, its button after the text at the right; the spinner at the first line's right end.
- (void)placeLines {
    const CGFloat width = self.bounds.size.width;
    const CGFloat spinnerRoom = _spinning ? kSpinnerSize + kGap : 0;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) {
        const CGFloat top = kPadding + kLineHeight * (CGFloat)i;
        NSButton *button = _buttons[i];
        CGFloat right = width - kSideInset - (i == 0 ? spinnerRoom : 0);
        if (!button.hidden) {
            const NSSize size = button.fittingSize;
            const CGFloat x = MAX(kSideInset, right - size.width);
            button.frame = NSMakeRect(x, top + floor((kLineHeight - size.height) / 2), MIN(size.width, right - x), size.height);
            right = x - kGap;
        }
        NSTextField *label = _labels[i];
        const CGFloat labelHeight = label.fittingSize.height;
        label.frame = NSMakeRect(kSideInset, top + floor((kLineHeight - labelHeight) / 2), MAX(0, right - kSideInset),
                                 labelHeight);
    }
    _spinner.frame = NSMakeRect(width - kSideInset - kSpinnerSize, kPadding + floor((kLineHeight - kSpinnerSize) / 2),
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
