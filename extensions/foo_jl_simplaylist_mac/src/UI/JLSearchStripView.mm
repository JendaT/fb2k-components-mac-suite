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

NSFont *litFont() {
    return [NSFont systemFontOfSize:[NSFont systemFontSizeForControlSize:NSControlSizeSmall] weight:NSFontWeightMedium];
}

NSFont *stripFont() {
    return [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
}

// The style icons' segments, by DisplayStyle value (List 0, Rows 1, Grid 2): an SF Symbol and the name it says.
struct StyleIcon {
    NSString *symbol;
    NSString *name;
};
const StyleIcon kStyleIcons[] = {
    {@"list.bullet", @"List"},
    {@"rectangle.grid.1x2", @"Rows"},
    {@"square.grid.2x2", @"Grid"},
};
constexpr NSInteger kStyleIconCount = (NSInteger)(sizeof(kStyleIcons) / sizeof(kStyleIcons[0]));

}  // namespace

@implementation JLSearchStripMenuItem

- (instancetype)initWithTitle:(NSString *)title
                      toolTip:(NSString *)toolTip
                          tag:(NSInteger)tag
                           on:(BOOL)on
                    separator:(BOOL)separator {
    self = [super init];
    if (self) {
        _title = [title copy];
        _toolTip = [toolTip copy];
        _tag = tag;
        _on = on;
        _separator = separator;
    }
    return self;
}

+ (instancetype)itemWithTitle:(NSString *)title toolTip:(NSString *)toolTip tag:(NSInteger)tag on:(BOOL)on {
    return [[self alloc] initWithTitle:title toolTip:toolTip tag:tag on:on separator:NO];
}

+ (instancetype)separatorItem {
    return [[self alloc] initWithTitle:@"" toolTip:nil tag:0 on:NO separator:YES];
}

@end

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
    NSSegmentedControl *_styleIcons;
    BOOL _styleIconsShown;
    NSInteger _litStyle;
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
        _litStyle = -1;
        _styleIcons = [self makeStyleIcons];
        [self addSubview:_styleIcons];
    }
    return self;
}

- (NSSegmentedControl *)makeStyleIcons {
    NSSegmentedControl *icons = [[NSSegmentedControl alloc] initWithFrame:NSZeroRect];
    icons.segmentCount = kStyleIconCount;
    icons.trackingMode = NSSegmentSwitchTrackingSelectOne;
    icons.controlSize = NSControlSizeSmall;
    for (NSInteger i = 0; i < kStyleIconCount; i++) {
        NSImage *image = [NSImage imageWithSystemSymbolName:kStyleIcons[i].symbol
                                   accessibilityDescription:kStyleIcons[i].name];
        if (image) {
            [icons setImage:image forSegment:i];
            [icons setImageScaling:NSImageScaleProportionallyDown forSegment:i];
        } else {
            [icons setLabel:kStyleIcons[i].name forSegment:i];
        }
        [icons setToolTip:[NSString stringWithFormat:@"Show the search view as %@", kStyleIcons[i].name] forSegment:i];
    }
    icons.selectedSegment = -1;
    icons.target = self;
    icons.action = @selector(styleIconClicked:);
    icons.hidden = YES;
    [icons sizeToFit];
    return icons;
}

- (NSSegmentedControl *)styleIcons {
    return _styleIcons;
}

- (BOOL)styleIconsShown {
    return _styleIconsShown;
}

- (void)setStyleIconsShown:(BOOL)shown {
    if (_styleIconsShown == shown) return;
    _styleIconsShown = shown;
    _styleIcons.hidden = !shown;
    [self placeLines];
}

- (NSInteger)litStyle {
    return _litStyle;
}

- (void)setLitStyle:(NSInteger)style {
    _litStyle = style >= 0 && style < kStyleIconCount ? style : -1;
    _styleIcons.selectedSegment = _litStyle;
}

- (void)styleIconClicked:(NSSegmentedControl *)sender {
    const NSInteger style = sender.selectedSegment;
    if (style < 0 || style >= kStyleIconCount) return;
    if (self.onStyleClick) self.onStyleClick(style);
}

// The room the icons take at the first line's right end, their gap included: 0 while hidden.
- (CGFloat)styleIconsRoom {
    return _styleIconsShown ? _styleIcons.fittingSize.width + kGap : 0;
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
        label.textColor = line.lit ? [NSColor labelColor] : [NSColor secondaryLabelColor];
        label.font = line.lit ? litFont() : stripFont();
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

// A prompt's text width at this strip width: short of the style icons on the first line.
- (CGFloat)promptTextWidth:(NSUInteger)index width:(CGFloat)width {
    return MAX(1, width - 2 * kSideInset - (index == 0 ? [self styleIconsRoom] : 0));
}

// A prompt's text at this strip width, wrapped.
- (CGFloat)promptTextHeight:(NSUInteger)index width:(CGFloat)width {
    const CGFloat textWidth = [self promptTextWidth:index width:width];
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

- (NSString *)litLineSpoken {
    for (JLSearchStripLine *line in _lines) {
        if (!line.lit) continue;
        NSString *sign = @" \u21B5";
        NSString *text = [line.text hasSuffix:sign] ? [line.text substringToIndex:line.text.length - sign.length] : line.text;
        return [text stringByReplacingOccurrencesOfString:@"\u21B5" withString:@"Return"];  // "· ↵ to show"
    }
    return nil;
}

- (void)announceLitLine {
    NSString *words = [self litLineSpoken];
    if (!words || !self.window) return;
    NSAccessibilityPostNotificationWithUserInfo(self.window, NSAccessibilityAnnouncementRequestedNotification, @{
        NSAccessibilityAnnouncementKey: words,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityHigh),
    });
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

// The lines' tooltips are the strip's, by line: it answers the mouse for its labels.
- (void)placeToolTips {
    [self removeAllToolTips];
    const CGFloat width = self.bounds.size.width;
    CGFloat top = kPadding;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) {
        const CGFloat height = [self lineHeight:i width:width];
        const CGFloat right = width - (i == 0 ? [self styleIconsRoom] : 0);
        if (_lines[i].toolTip.length > 0 && right > 0) {
            [self addToolTipRect:NSMakeRect(0, top, right, height) owner:self userData:(void *)(intptr_t)i];
        }
        top += height;
    }
}

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const NSUInteger index = (NSUInteger)(intptr_t)data;
    return index < _lines.count ? _lines[index].toolTip ?: @"" : @"";
}

// Each line's label from the left, its button after the text at the right; a prompt's text over the whole width and its
// buttons under it at the right; at the first line's right end the style icons, and the spinner left of them.
- (void)placeLines {
    [self placeToolTips];
    const CGFloat width = self.bounds.size.width;
    const CGFloat iconsRoom = [self styleIconsRoom];
    const CGFloat spinnerRoom = _spinning ? kSpinnerSize + kGap : 0;
    CGFloat top = kPadding;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) {
        NSTextField *label = _labels[i];
        if (_lines[i].prompt) {
            const CGFloat textHeight = [self promptTextHeight:i width:width];
            label.frame = NSMakeRect(kSideInset, top, [self promptTextWidth:i width:width], textHeight);
            [self placeButtons:@[_buttons[i], _secondButtons[i]]
                         right:width - kSideInset
                           top:top + textHeight + kPromptTextGap
                        height:kButtonRowHeight];
            top += textHeight + kPromptTextGap + kButtonRowHeight;
            continue;
        }
        const CGFloat right = [self placeButtons:@[_buttons[i]]
                                           right:width - kSideInset - (i == 0 ? iconsRoom + spinnerRoom : 0)
                                             top:top
                                          height:kLineHeight];
        const CGFloat labelHeight = label.fittingSize.height;
        label.frame = NSMakeRect(kSideInset, top + std::floor((kLineHeight - labelHeight) / 2), MAX(0, right - kSideInset),
                                 labelHeight);
        top += kLineHeight;
    }
    _spinner.frame = NSMakeRect(width - kSideInset - iconsRoom - kSpinnerSize,
                                kPadding + std::floor((kLineHeight - kSpinnerSize) / 2), kSpinnerSize, kSpinnerSize);
    const NSSize icons = _styleIcons.fittingSize;
    _styleIcons.frame = NSMakeRect(MAX(kSideInset, width - kSideInset - icons.width),
                                   kPadding + std::floor((kLineHeight - icons.height) / 2), icons.width, icons.height);
}

- (void)buttonClicked:(NSButton *)sender {
    if (self.onAction) self.onAction(sender.tag);
}

- (NSInteger)lineIndexAtPoint:(NSPoint)point {
    const CGFloat width = self.bounds.size.width;
    if (point.x < 0 || point.x >= width) return -1;
    CGFloat top = kPadding;
    for (NSUInteger i = 0; i < _lines.count && i < _labels.count; i++) {
        const CGFloat height = [self lineHeight:i width:width];
        if (point.y >= top && point.y < top + height) return (NSInteger)i;
        top += height;
    }
    return -1;
}

// A label takes no click: the strip answers for it, so a click on a line's text reaches mouseDown: here. Buttons and
// the style icons keep theirs.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    return [hit isKindOfClass:[NSTextField class]] ? self : hit;
}

- (void)mouseDown:(NSEvent *)event {
    const NSInteger index = [self lineIndexAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    if (index < 0 || (NSUInteger)index >= _lines.count) return;
    JLSearchStripLine *line = _lines[(NSUInteger)index];
    if (line.prompt || line.tag < 0) return;
    if (self.onLineClick) self.onLineClick(line.tag);
}

- (NSMenu *)menuAtPoint:(NSPoint)point {
    if (_menuItems.count == 0 || !NSPointInRect(point, self.bounds)) return nil;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (JLSearchStripMenuItem *each in _menuItems) {
        if (each.separator) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:each.title
                                                      action:@selector(menuItemChosen:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = each.tag;
        item.toolTip = each.toolTip;
        item.state = each.on ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }
    return menu;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return [self menuAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)menuItemChosen:(NSMenuItem *)sender {
    if (self.onMenuItem) self.onMenuItem(sender.tag);
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!_showsBorder || _lines.count == 0) return;
    const NSRect bounds = self.bounds;
    [[NSColor separatorColor] setFill];
    NSRectFill(NSIntersectionRect(dirtyRect, NSMakeRect(0, bounds.size.height - 1, bounds.size.width, 1)));
}

@end
