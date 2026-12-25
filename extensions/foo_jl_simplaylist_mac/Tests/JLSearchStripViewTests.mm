//
//  JLSearchStripViewTests.mm
//  foo_simplaylist_mac
//
//  The search strip's style icons (UI/JLSearchStripView.h, display-profiles design A.5, H6), window-less: List, Rows and
//  Grid as one segmented control at the first line's right end, inside the strip, its line's button and the spinner left
//  of it with nothing overlapping; hidden, the line takes the room back; the lit segment follows litStyle, none for a
//  value that is no style; a click hands the clicked style to onStyleClick once; a prompt on the first line wraps short of
//  the icons; the strip's height is the same with them shown. U3-1 P3: a point finds its line; a left-click on a source's
//  line, its text included, hands its tag over once, and one on a notice, a prompt or a button doesn't. S43 (U3-1 P6): a
//  right-click anywhere in the strip, on a line or off every one, gives the menu of menuItems, each item with its title,
//  tooltip, tag and check mark, the separators between; choosing one hands its tag to onMenuItem once; outside the strip, or
//  with no items, no menu. S49: the lit line in words. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/JLSearchStripView.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/JLSearchStripView.h"
#import "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace {

NSProgressIndicator *spinnerOf(NSView *strip) {
    for (NSView *view in strip.subviews) {
        if ([view isKindOfClass:[NSProgressIndicator class]]) return (NSProgressIndicator *)view;
    }
    return nil;
}

bool apart(NSRect a, NSRect b) {
    return NSIsEmptyRect(NSIntersectionRect(a, b));
}

void testIcons() {
    g_context = "the icons";
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 420, 60)];
    strip.lines = @[[JLSearchStripLine lineWithText:@"Local: 1,204 tracks" action:@"Show" tag:0],
                    [JLSearchStripLine lineWithText:@"A notice" action:nil tag:-1]];
    const CGFloat heightWithout = [strip preferredHeightForWidth:420];
    NSSegmentedControl *icons = strip.styleIcons;
    CHECK(icons != nil && icons.superview == strip, "in the strip");
    CHECK(icons.hidden, "hidden until shown");
    CHECK_EQ(icons.segmentCount, 3, "List, Rows, Grid");
    CHECK(icons.trackingMode == NSSegmentSwitchTrackingSelectOne, "one lit");

    strip.styleIconsShown = YES;
    strip.litStyle = 1;
    CHECK(!icons.hidden, "shown");
    CHECK_EQ(icons.selectedSegment, 1, "Rows lit");
    CHECK(NSContainsRect(strip.bounds, icons.frame), "inside the strip");
    CHECK(std::abs(NSMaxX(icons.frame) - (420 - 12)) < 0.5, "at the right end, the side inset in");
    CHECK(NSMinY(icons.frame) >= 0 && NSMaxY(icons.frame) <= 4 + 20 + 2, "on the first line");
    NSButton *show = [strip buttonTitled:@"Show"];
    CHECK(show != nil && NSMaxX(show.frame) <= NSMinX(icons.frame), "the line's button left of them");
    CHECK_EQ((long)[strip preferredHeightForWidth:420], (long)heightWithout, "the strip's height unchanged");

    g_context = "the icons: with the spinner";
    strip.spinning = YES;
    NSProgressIndicator *spinner = spinnerOf(strip);
    CHECK(spinner != nil && NSMaxX(spinner.frame) <= NSMinX(icons.frame), "the spinner left of them");
    CHECK(apart(spinner.frame, show.frame) && apart(spinner.frame, icons.frame) && apart(show.frame, icons.frame),
          "nothing overlaps");
    strip.spinning = NO;

    g_context = "the icons: lit";
    for (NSInteger style : {0, 2, 1}) {
        strip.litStyle = style;
        CHECK_EQ(icons.selectedSegment, style, "the style lit");
    }
    for (NSInteger style : {-1, 3, 99}) {
        strip.litStyle = style;
        CHECK_EQ(icons.selectedSegment, -1, "no style: none lit");
    }

    g_context = "the icons: a click";
    __block std::vector<NSInteger> clicks;
    strip.onStyleClick = ^(NSInteger style) {
        clicks.push_back(style);
    };
    icons.selectedSegment = 2;
    [icons sendAction:icons.action to:icons.target];
    CHECK(clicks.size() == 1 && clicks[0] == 2, "Grid handed over once");

    g_context = "the icons: hidden again";
    strip.styleIconsShown = NO;
    CHECK(icons.hidden, "hidden");
    CHECK(std::abs(NSMaxX(show.frame) - (420 - 12)) < 0.5, "the button back at the right end");
}

void testPromptFirst() {
    g_context = "a prompt on the first line";
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 300, 120)];
    strip.styleIconsShown = YES;
    strip.litStyle = 0;
    strip.lines = @[[JLSearchStripLine promptWithText:@"Browsing is off. Turn it on to show results in the Browser panel, "
                                                      @"and to keep playback where it is."
                                               action:@"Turn On Browsing"
                                                  tag:-3
                                         secondAction:@"Not Now"
                                            secondTag:-4]];
    NSSegmentedControl *icons = strip.styleIcons;
    NSTextField *label = nil;
    for (NSView *view in strip.subviews) {
        if ([view isKindOfClass:[NSTextField class]] && !view.hidden) label = (NSTextField *)view;
    }
    CHECK(label != nil && NSMaxX(label.frame) <= NSMinX(icons.frame), "its text wraps short of the icons");
    NSButton *turnOn = [strip buttonTitled:@"Turn On Browsing"];
    CHECK(turnOn != nil && NSMinY(turnOn.frame) >= NSMaxY(label.frame), "its buttons under the text");
    CHECK(apart(turnOn.frame, icons.frame), "and clear of the icons");
}

// A left click at a point in the strip, in its window's coordinates.
NSEvent *clickAt(NSView *strip, NSPoint point) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                              location:[strip convertPoint:point toView:nil]
                         modifierFlags:0
                             timestamp:0
                          windowNumber:strip.window.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:1];
}

// What a click at a point reaches: the view the window would hit, and its mouseDown:.
void clickThrough(NSView *strip, NSPoint point) {
    NSView *root = strip.window.contentView;
    NSView *hit = [root hitTest:[root.superview convertPoint:[strip convertPoint:point toView:nil] fromView:nil]];
    [hit mouseDown:clickAt(strip, point)];
}

void testLineClick() {
    g_context = "a click on a line";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 120)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 420, 120)];
    window.contentView = strip;
    strip.lines = @[[JLSearchStripLine lineWithText:@"Local: 1,204 tracks" action:nil tag:0],
                    [JLSearchStripLine lineWithText:@"TIDAL: signed out" action:@"Sign In" tag:1],
                    [JLSearchStripLine lineWithText:@"A notice" action:nil tag:-1]];
    __block std::vector<NSInteger> clicks;
    strip.onLineClick = ^(NSInteger tag) {
        clicks.push_back(tag);
    };
    CHECK([strip lineIndexAtPoint:NSMakePoint(30, 4 + 10)] == 0, "the first line");
    CHECK([strip lineIndexAtPoint:NSMakePoint(30, 4 + 20 + 10)] == 1, "the second");
    CHECK([strip lineIndexAtPoint:NSMakePoint(30, 4 + 40 + 10)] == 2, "the third");
    CHECK([strip lineIndexAtPoint:NSMakePoint(30, 2)] == -1, "the padding above: none");
    CHECK([strip lineIndexAtPoint:NSMakePoint(30, 4 + 60 + 10)] == -1, "below the last: none");
    clickThrough(strip, NSMakePoint(30, 4 + 10));
    CHECK(clicks == std::vector<NSInteger>({0}), "on Local's text: its tag, once");
    clickThrough(strip, NSMakePoint(300, 4 + 20 + 10));
    CHECK(clicks == std::vector<NSInteger>({0, 1}), "on TIDAL's line past its text: its tag");
    clickThrough(strip, NSMakePoint(30, 4 + 40 + 10));
    CHECK(clicks.size() == 2, "on a notice: nothing");
    NSButton *signIn = [strip buttonTitled:@"Sign In"];
    CHECK(signIn != nil && [strip hitTest:[strip.superview ?: strip convertPoint:NSMakePoint(NSMidX(signIn.frame),
                                                                                             NSMidY(signIn.frame))
                                                                        fromView:strip]] != strip,
          "the button keeps its click");
    strip.lines = @[[JLSearchStripLine promptWithText:@"Browsing is off." action:@"Turn On Browsing" tag:-3
                                         secondAction:@"Not Now" secondTag:-4]];
    clickThrough(strip, NSMakePoint(30, 4 + 6));
    CHECK(clicks.size() == 2, "on a prompt: nothing");
}

// A right click at a point in the strip, in its window's coordinates.
NSEvent *rightClickAt(NSView *strip, NSPoint point) {
    return [NSEvent mouseEventWithType:NSEventTypeRightMouseDown
                              location:[strip convertPoint:point toView:nil]
                         modifierFlags:0
                             timestamp:0
                          windowNumber:strip.window.windowNumber
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:1];
}

void testMenu() {
    g_context = "the right-click menu";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 120)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 420, 120)];
    window.contentView = strip;
    strip.lines = @[[JLSearchStripLine lineWithText:@"Library: 12 tracks" action:nil tag:0],
                    [JLSearchStripLine lineWithText:@"Only in Playlists: 40 tracks" action:nil tag:1],
                    [JLSearchStripLine lineWithText:@"A notice" action:nil tag:-1]];
    CHECK([strip menuForEvent:rightClickAt(strip, NSMakePoint(30, 4 + 10))] == nil, "no items: no menu");
    __block int chosen = 0;
    __block NSInteger chosenTag = 0;
    strip.menuItems = @[[JLSearchStripMenuItem itemWithTitle:@"Preview" toolTip:nil tag:1 on:YES],
                        [JLSearchStripMenuItem itemWithTitle:@"Fill" toolTip:nil tag:2 on:NO],
                        [JLSearchStripMenuItem separatorItem],
                        [JLSearchStripMenuItem itemWithTitle:@"Split" toolTip:@"Splits Local in two." tag:3 on:NO]];
    strip.onMenuItem = ^(NSInteger tag) {
        chosen++;
        chosenTag = tag;
    };
    NSMenu *menu = [strip menuForEvent:rightClickAt(strip, NSMakePoint(30, 4 + 10))];
    CHECK(menu != nil && menu.numberOfItems == 4, "on the first line: the menu, its items in order");
    NSArray<NSMenuItem *> *items = menu.itemArray;
    CHECK([items[0].title isEqualToString:@"Preview"] && [items[1].title isEqualToString:@"Fill"] &&
              [items[3].title isEqualToString:@"Split"],
          "their titles");
    CHECK(items[2].isSeparatorItem && !items[0].isSeparatorItem && !items[3].isSeparatorItem, "the separator between");
    CHECK(items[0].state == NSControlStateValueOn && items[1].state == NSControlStateValueOff &&
              items[3].state == NSControlStateValueOff,
          "a check mark on the one that is on");
    CHECK(items[0].toolTip == nil && [items[3].toolTip isEqualToString:@"Splits Local in two."], "their tooltips");
    CHECK(items[0].enabled && items[1].enabled && items[3].enabled, "all enabled");
    [menu performActionForItemAtIndex:1];
    CHECK(chosen == 1 && chosenTag == 2, "choosing one hands its tag over once");
    [menu performActionForItemAtIndex:3];
    CHECK(chosen == 2 && chosenTag == 3, "and another its own");
    strip.menuItems = @[[JLSearchStripMenuItem itemWithTitle:@"Split" toolTip:nil tag:3 on:YES]];
    NSMenu *on = [strip menuForEvent:rightClickAt(strip, NSMakePoint(300, 4 + 20 + 10))];
    CHECK(on != nil && on.numberOfItems == 1 && on.itemArray.firstObject.state == NSControlStateValueOn,
          "on the second line past its text: the items as they are now");
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 40 + 10)] != nil, "on a notice too");
    CHECK([strip menuAtPoint:NSMakePoint(30, 2)] != nil, "in the padding above");
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 60 + 10)] != nil, "below the last line");
    CHECK([strip menuAtPoint:NSMakePoint(419, 119)] != nil, "in the far corner");
    CHECK([strip menuAtPoint:NSMakePoint(30, 121)] == nil && [strip menuAtPoint:NSMakePoint(-1, 10)] == nil,
          "outside the strip: none");
    CHECK(chosen == 2, "made menus call nothing by themselves");
    strip.lines = @[];
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 10)] != nil, "with no lines too");
}

// S49: what VoiceOver hears of the lit line.
void testSpoken() {
    g_context = "the lit line in words";
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 420, 60)];
    JLSearchStripLine *local = [JLSearchStripLine lineWithText:@"Local: 3 tracks" action:nil tag:0];
    JLSearchStripLine *other = [JLSearchStripLine lineWithText:@"TIDAL: 2 tracks \u21B5" action:nil tag:1];
    strip.lines = @[local, other];
    CHECK([strip litLineSpoken] == nil, "none lit");
    other.lit = YES;
    strip.lines = @[local, other];
    CHECK([[strip litLineSpoken] isEqualToString:@"TIDAL: 2 tracks"], "the lit one, without its sign");
    other.text = @"TIDAL: 2 tracks \u00B7 \u21B5 to show";
    strip.lines = @[local, other];
    CHECK([[strip litLineSpoken] isEqualToString:@"TIDAL: 2 tracks \u00B7 Return to show"], "the sign as a word");
}

// Where each part is, at a wide and a narrow strip; the labels' looks, the tooltips and the border.
void testPlaces() {
    g_context = "the parts' places";
    JLSearchStripView *strip = [[JLSearchStripView alloc] initWithFrame:NSMakeRect(0, 0, 420, 90)];
    JLSearchStripLine *first = [JLSearchStripLine lineWithText:@"Local: 1,204 tracks" action:@"Show" tag:0];
    first.lit = YES;
    first.toolTip = @"The library";
    strip.lines = @[first, [JLSearchStripLine lineWithText:@"A notice" action:@"" tag:-1],
                    [JLSearchStripLine promptWithText:@"Browsing is off. Turn it on to show results in the Browser panel."
                                               action:@"Turn On" tag:-3 secondAction:@"Not Now" secondTag:-4]];
    strip.styleIconsShown = YES;
    strip.spinning = YES;
    NSMutableArray<NSTextField *> *labels = [NSMutableArray array];
    for (NSView *view in strip.subviews) {
        if ([view isKindOfClass:[NSTextField class]]) [labels addObject:(NSTextField *)view];
    }
    CHECK(labels.count == 3, "a label a line");
    NSButton *show = [strip buttonTitled:@"Show"], *on = [strip buttonTitled:@"Turn On"], *off = [strip buttonTitled:@"Not Now"];
    const CGFloat icons = strip.styleIcons.fittingSize.width;
    for (CGFloat width : {420.0, 150.0}) {
        [strip setFrameSize:NSMakeSize(width, 120)];
        CHECK_DOUBLE_EQ(NSMinX(strip.styleIcons.frame), std::max<CGFloat>(12, width - 12 - icons), "the icons");
        CHECK_DOUBLE_EQ(NSMinX(spinnerOf(strip).frame), width - 12 - icons - 6 - 14, "the spinner left of them");
        CHECK_DOUBLE_EQ(NSMinY(spinnerOf(strip).frame), 7, "in the middle of the first line");
        const CGFloat right = width - 12 - icons - 6 - 14 - 6;
        const CGFloat x = std::max<CGFloat>(12, right - show.fittingSize.width);
        CHECK_DOUBLE_EQ(NSMinX(show.frame), x, "the button left of the spinner");
        CHECK_DOUBLE_EQ(NSWidth(show.frame), std::min(show.fittingSize.width, right - x), "as wide as there is room");
        CHECK_DOUBLE_EQ(NSMinY(show.frame), 4 + std::floor((20 - show.fittingSize.height) / 2), "centred");
        CHECK_DOUBLE_EQ(NSWidth(labels[0].frame), std::max<CGFloat>(0, x - 6 - 12), "the text up to it");
        CHECK_DOUBLE_EQ(NSWidth(labels[1].frame), width - 24, "a line with no button: the whole width");
        CHECK_DOUBLE_EQ(NSMinY(labels[1].frame), 24 + std::floor((20 - labels[1].fittingSize.height) / 2), "the second line");
        CHECK_DOUBLE_EQ(NSMinY(labels[2].frame), 44, "a prompt from its line's top");
        CHECK_DOUBLE_EQ(NSWidth(labels[2].frame), width - 24, "over the width");
        CHECK_DOUBLE_EQ(NSMaxX(on.frame), width - 12, "its first button at the right");
        CHECK_DOUBLE_EQ(NSMaxX(off.frame), NSMinX(on.frame) - 6, "its second left of that");
        CHECK_DOUBLE_EQ(NSMinY(on.frame), NSMaxY(labels[2].frame) + 2 + std::floor((24 - on.fittingSize.height) / 2), "under the text");
        CHECK_DOUBLE_EQ([strip preferredHeightForWidth:width], NSMaxY(labels[2].frame) + 2 + 24 + 4, "the height at this width");
        CHECK([strip lineIndexAtPoint:NSMakePoint(20, NSMaxY(on.frame))] == 2 &&
                  [strip lineIndexAtPoint:NSMakePoint(width, 10)] == -1,
              "the buttons are the prompt's line; nothing past the edge");
    }
    CHECK([labels[0].textColor isEqual:NSColor.labelColor] && [labels[1].textColor isEqual:NSColor.secondaryLabelColor] &&
              [labels[0].font isEqual:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]] &&
              [labels[1].font isEqual:[NSFont systemFontOfSize:11]],
          "the lit line stronger");
    CHECK(labels[2].maximumNumberOfLines == 0 && labels[0].maximumNumberOfLines == 1 &&
              labels[0].lineBreakMode == NSLineBreakByTruncatingTail,
          "a prompt wraps, a line is cut");
    id<NSViewToolTipOwner> owner = (id<NSViewToolTipOwner>)strip;
    CHECK([[owner view:strip stringForToolTip:0 point:NSZeroPoint userData:(void *)0] isEqualToString:@"The library"] &&
              [[owner view:strip stringForToolTip:0 point:NSZeroPoint userData:(void *)1] isEqualToString:@""],
          "a line's tooltip");
    CHECK([[strip.styleIcons toolTipForSegment:1] isEqualToString:@"Show the search view as Rows"], "an icon's tooltip");
    strip.lines = @[];
    CHECK([strip preferredHeightForWidth:420] == 0, "no lines: no height");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testPlaces();
        testIcons();
        testPromptFirst();
        testLineClick();
        testMenu();
        testSpoken();
    }
    TEST_MAIN_END();
}
