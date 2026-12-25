//
//  JLSearchStripView.mm
//  foo_simplaylist_mac
//

#import "JLSearchStripView.h"

#include "../Core/CoreNames.h"
#include "Bridge.h"
#include "simplaylist/SearchStrip.h"

#include <iterator>

namespace {

SearchStripLine coreLine(JLSearchStripLine *line) {
    return {.text = jl::str(line.text),
            .action = jl::str(line.actionTitle),
            .tag = line.tag,
            .secondAction = jl::str(line.secondActionTitle),
            .secondTag = line.secondTag,
            .prompt = static_cast<bool>(line.prompt),
            .lit = static_cast<bool>(line.lit),
            .toolTip = jl::str(line.toolTip)};
}

// By kSearchStyleIcons' order.
NSString *const kStyleSymbols[] = {@"list.bullet", @"rectangle.grid.1x2", @"square.grid.2x2"};
static_assert(std::size(kStyleSymbols) == std::size(kSearchStyleIcons));

// The controls' sizes for the core's layout.
struct Controls final : SearchStripControls {
    NSArray<NSTextField *> *labels;
    NSArray<NSButton *> *buttons, *secondButtons;
    NSSegmentedControl *icons;

    jl::Size button(size_t line, bool second) override { return jl::size((second ? secondButtons : buttons)[line].fittingSize); }
    double textHeight(size_t line) override { return labels[line].fittingSize.height; }
    double promptHeight(size_t line, double width) override {
        return [labels[line].cell cellSizeForBounds:NSMakeRect(0, 0, width, 10000)].height;
    }
    jl::Size styleIcons() override { return jl::size(icons.fittingSize); }
};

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
    NSSegmentedControl *_styleIcons;
    NSInteger _litStyle;
    SearchStrip _strip;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _lines = @[];
        _labels = [NSMutableArray array];
        _buttons = [NSMutableArray array];
        _secondButtons = [NSMutableArray array];
        _spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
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
    icons.segmentCount = kSearchStyleIconCount;
    icons.trackingMode = NSSegmentSwitchTrackingSelectOne;
    icons.controlSize = NSControlSizeSmall;
    for (NSInteger i = 0; i < kSearchStyleIconCount; i++) {
        NSString *name = @(kSearchStyleIcons[i].name);
        NSImage *image = [NSImage imageWithSystemSymbolName:kStyleSymbols[i] accessibilityDescription:name];
        if (image) {
            [icons setImage:image forSegment:i];
            [icons setImageScaling:NSImageScaleProportionallyDown forSegment:i];
        } else {
            [icons setLabel:name forSegment:i];
        }
        [icons setToolTip:@(kSearchStyleIcons[i].toolTip) forSegment:i];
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
    return _strip.styleIcons;
}

- (void)setStyleIconsShown:(BOOL)shown {
    if (_strip.styleIcons == static_cast<bool>(shown)) return;
    _strip.styleIcons = shown;
    _styleIcons.hidden = !shown;
    [self placeLines];
}

- (NSInteger)litStyle {
    return _litStyle;
}

- (void)setLitStyle:(NSInteger)style {
    _litStyle = (NSInteger)searchStyleIconOf(style).value_or(-1);
    _styleIcons.selectedSegment = _litStyle;
}

- (void)styleIconClicked:(NSSegmentedControl *)sender {
    const std::optional<int64_t> style = searchStyleIconOf(sender.selectedSegment);
    if (style && self.onStyleClick) self.onStyleClick((NSInteger)*style);
}

- (Controls)controls {
    Controls controls;
    controls.labels = _labels;
    controls.buttons = _buttons;
    controls.secondButtons = _secondButtons;
    controls.icons = _styleIcons;
    return controls;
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
    button.font = jl::font(SearchStrip::buttonFont());
    [self addSubview:button];
    return button;
}

- (void)setLines:(NSArray<JLSearchStripLine *> *)lines {
    _lines = [lines copy] ?: @[];
    _strip.lines.clear();
    for (JLSearchStripLine *line in _lines) _strip.lines.push_back(coreLine(line));
    while (_labels.count < _lines.count) {
        NSTextField *label = [NSTextField labelWithString:@""];
        [self addSubview:label];
        [_labels addObject:label];
        [_buttons addObject:[self makeButton]];
        [_secondButtons addObject:[self makeButton]];
    }
    for (NSUInteger i = 0; i < _labels.count; i++) {
        const bool used = i < _strip.lines.size();
        const SearchStripLine line = used ? _strip.lines[i] : SearchStripLine();
        NSTextField *label = _labels[i];
        label.stringValue = jl::ns(line.text);
        label.hidden = !used;
        label.textColor = jl::colour({SearchStrip::colourOf(line)}, nil);
        label.font = jl::font(SearchStrip::fontOf(line));
        label.cell.wraps = line.prompt;
        label.lineBreakMode = line.prompt ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
        label.maximumNumberOfLines = line.prompt ? 0 : 1;
        _buttons[i].title = jl::ns(line.action);
        _buttons[i].tag = line.tag;
        _buttons[i].hidden = !SearchStrip::hasButton(line);
        [_buttons[i] sizeToFit];
        _secondButtons[i].title = jl::ns(line.secondAction);
        _secondButtons[i].tag = line.secondTag;
        _secondButtons[i].hidden = !SearchStrip::hasSecondButton(line);
        [_secondButtons[i] sizeToFit];
    }
    [self placeLines];
}

- (BOOL)spinning {
    return _strip.spinning;
}

- (void)setSpinning:(BOOL)spinning {
    if (_strip.spinning == static_cast<bool>(spinning)) return;
    _strip.spinning = spinning;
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

- (CGFloat)preferredHeightForWidth:(CGFloat)width {
    Controls controls = [self controls];
    return _strip.heightFor(width, controls);
}

- (NSArray<NSString *> *)shownTexts {
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    for (JLSearchStripLine *line in _lines) [texts addObject:line.text];
    return texts;
}

- (NSString *)litLineSpoken {
    const std::optional<std::string> words = _strip.litLineSpoken();
    return words ? jl::ns(*words) : nil;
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

- (NSString *)view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data {
    const NSUInteger index = (NSUInteger)(intptr_t)data;
    return index < _lines.count ? _lines[index].toolTip ?: @"" : @"";
}

// The lines' tooltips are the strip's, by line: it answers the mouse for its labels.
- (void)placeLines {
    [self removeAllToolTips];
    Controls controls = [self controls];
    const SearchStripPlaces places = _strip.place(self.bounds.size.width, controls);
    for (size_t i = 0; i < places.lines.size(); i++) {
        const SearchStripPlaces::Line &line = places.lines[i];
        _labels[i].frame = jl::cg(line.text);
        if (line.button) _buttons[i].frame = jl::cg(*line.button);
        if (line.secondButton) _secondButtons[i].frame = jl::cg(*line.secondButton);
        if (line.toolTip) [self addToolTipRect:jl::cg(*line.toolTip) owner:self userData:(void *)(intptr_t)i];
    }
    _spinner.frame = jl::cg(places.spinner);
    _styleIcons.frame = jl::cg(places.styleIcons);
}

- (void)buttonClicked:(NSButton *)sender {
    if (self.onAction) self.onAction(sender.tag);
}

- (NSInteger)lineIndexAtPoint:(NSPoint)point {
    Controls controls = [self controls];
    const std::optional<size_t> line = _strip.lineAt(jl::point(point), self.bounds.size.width, controls);
    return line ? (NSInteger)*line : -1;
}

// A label takes no click: the strip answers for it, so a click on a line's text reaches mouseDown: here. Buttons and
// the style icons keep theirs.
- (NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    return [hit isKindOfClass:[NSTextField class]] ? self : hit;
}

- (void)mouseDown:(NSEvent *)event {
    Controls controls = [self controls];
    const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    const std::optional<int64_t> source = _strip.sourceAt(jl::point(point), self.bounds.size.width, controls);
    if (source && self.onLineClick) self.onLineClick((NSInteger)*source);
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
    const std::optional<jl::Rect> border = _showsBorder ? _strip.border(jl::size(self.bounds.size)) : std::nullopt;
    if (!border) return;
    [[NSColor separatorColor] setFill];
    NSRectFill(NSIntersectionRect(dirtyRect, jl::cg(*border)));
}

@end
