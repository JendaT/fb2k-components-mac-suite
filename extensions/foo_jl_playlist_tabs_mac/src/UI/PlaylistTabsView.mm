//
//  PlaylistTabsView.mm
//  foo_jl_playlist_tabs
//

#import "PlaylistTabsView.h"
#include "Bridge.h"
#include "playlist_tabs/TabsLayout.h"

using namespace jl::playlist_tabs;

#pragma mark - One tab

@interface PlaylistTabButton : NSView
@property (nonatomic, weak) PlaylistTabsView *bar;
- (void)setTab:(const Tab &)tab in:(const TabList &)list;
- (CGFloat)textWidth;
@end

@implementation PlaylistTabButton {
    std::string _playlist;
    NSString *_name, *_text;
    BOOL _active, _playing;
}

- (void)setTab:(const Tab &)tab in:(const TabList &)list {
    _playlist = tab.id;
    _name = jl::ns(tab.name);
    _text = jl::ns(tabText(tab, list));
    _active = tab.id == list.active;
    _playing = tab.id == list.playing;
    self.toolTip = _name;
    self.needsDisplay = YES;
}

- (NSDictionary *)textAttributes {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentCenter;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    return @{NSFontAttributeName : [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
             NSForegroundColorAttributeName : _active ? NSColor.alternateSelectedControlTextColor : NSColor.labelColor,
             NSParagraphStyleAttributeName : style};
}

- (CGFloat)textWidth { return [_text sizeWithAttributes:self.textAttributes].width; }

- (void)drawRect:(NSRect)dirtyRect {
    [(_active ? NSColor.controlAccentColor : NSColor.quaternaryLabelColor) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:5 yRadius:5] fill];
    NSDictionary *attributes = self.textAttributes;
    const CGFloat height = ceil([_text sizeWithAttributes:attributes].height);
    [_text drawInRect:NSMakeRect(kTabPadding, floor((NSHeight(self.bounds) - height) / 2), NSWidth(self.bounds) - 2 * kTabPadding, height)
        withAttributes:attributes];
}

- (void)mouseDown:(NSEvent *)event {
    if (_bar.onClick) _bar.onClick(_playlist, (int)event.clickCount);
}

// On release over the tab, so a press can still be taken back.
- (void)otherMouseUp:(NSEvent *)event {
    const BOOL inside = NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds);
    if (event.buttonNumber == 2 && inside && _bar.onMiddleClick) _bar.onMiddleClick(_playlist);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return _bar.menuFor ? _bar.menuFor(_playlist) : nil;
}

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityRadioButtonRole; }
- (NSString *)accessibilityLabel { return _name; }
- (id)accessibilityValue { return @(_active); }
- (NSString *)accessibilityHelp { return _playing ? @"Playing" : nil; }

- (BOOL)accessibilityPerformPress {
    if (_bar.onClick) _bar.onClick(_playlist, 1);
    return YES;
}

- (BOOL)accessibilityPerformShowMenu {
    NSMenu *menu = _bar.menuFor ? _bar.menuFor(_playlist) : nil;
    return [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, 0) inView:self];
}

@end

#pragma mark - Scrolling

@interface PlaylistTabsRow : NSView
@end

@implementation PlaylistTabsRow
- (BOOL)isFlipped { return YES; }
@end

@interface PlaylistTabsScrollView : NSScrollView
@end

@implementation PlaylistTabsScrollView

// A mouse wheel only turns up and down, and the row only moves sideways.
- (void)scrollWheel:(NSEvent *)event {
    if (event.scrollingDeltaX != 0 || event.scrollingDeltaY == 0) {
        [super scrollWheel:event];
        return;
    }
    NSClipView *clip = self.contentView;
    NSRect bounds = clip.bounds;
    bounds.origin.x -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 20);
    [clip scrollToPoint:[clip constrainBoundsRect:bounds].origin];
    [self reflectScrolledClipView:clip];
}

@end

#pragma mark - The bar

@implementation PlaylistTabsView {
    PlaylistTabsScrollView *_scroll;
    PlaylistTabsRow *_row;
    NSButton *_newButton;
    NSArray<PlaylistTabButton *> *_buttons;
    std::string _active;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _buttons = @[];
    _row = [[PlaylistTabsRow alloc] initWithFrame:NSZeroRect];
    _scroll = [[PlaylistTabsScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.drawsBackground = NO;
    _scroll.verticalScrollElasticity = NSScrollElasticityNone;
    _scroll.documentView = _row;
    _newButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"New Playlist"]
                                    target:self
                                    action:@selector(newPlaylist:)];
    _newButton.bordered = NO;
    _newButton.toolTip = @"New Playlist";
    [self addSubview:_scroll];
    [self addSubview:_newButton];

    // Prevent container limiting
    for (NSNumber *orientation in @[ @(NSLayoutConstraintOrientationHorizontal), @(NSLayoutConstraintOrientationVertical) ]) {
        [self setContentHuggingPriority:1 forOrientation:(NSLayoutConstraintOrientation)orientation.integerValue];
        [self setContentCompressionResistancePriority:1 forOrientation:(NSLayoutConstraintOrientation)orientation.integerValue];
    }
    // Always one row high in a splitter: there is nothing to show in more. Weaker than what sizes the window.
    NSLayoutConstraint *height = [self.heightAnchor constraintEqualToConstant:kBarHeight];
    height.priority = NSLayoutPriorityDragThatCannotResizeWindow - 1;
    height.active = YES;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (void)newPlaylist:(id)sender {
    if (_onNew) _onNew();
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return _menuFor ? _menuFor(std::string()) : nil;
}

- (void)showList:(const TabList &)list {
    // The views are reused in order, so a rename or a switch doesn't rebuild the row.
    NSMutableArray<PlaylistTabButton *> *buttons = [_buttons mutableCopy];
    while (buttons.count > list.tabs.size()) {
        [buttons.lastObject removeFromSuperview];
        [buttons removeLastObject];
    }
    while (buttons.count < list.tabs.size()) {
        PlaylistTabButton *button = [[PlaylistTabButton alloc] initWithFrame:NSZeroRect];
        button.bar = self;
        [_row addSubview:button];
        [buttons addObject:button];
    }
    _buttons = buttons;
    PlaylistTabButton *active = nil;
    for (size_t i = 0; i < list.tabs.size(); i++) {
        [buttons[i] setTab:list.tabs[i] in:list];
        if (list.tabs[i].id == list.active) active = buttons[i];
    }
    [self layoutBar];
    if (_active != list.active) [active scrollRectToVisible:active.bounds];
    _active = list.active;
}

- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self layoutBar];
}

- (void)layoutBar {
    std::vector<double> widths;
    for (PlaylistTabButton *button in _buttons) widths.push_back(button.textWidth);
    const BarLayout layout = jl::playlist_tabs::layoutBar(jl::size(self.bounds.size), widths);
    for (size_t i = 0; i < layout.tabs.size(); i++) _buttons[i].frame = jl::cg(layout.tabs[i]);
    _scroll.frame = jl::cg(layout.visible);
    _row.frame = NSMakeRect(0, 0, layout.rowWidth, layout.visible.h);
    _newButton.frame = jl::cg(layout.newButton);
}

@end
