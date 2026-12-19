//
//  JLSearchStripViewTests.mm
//  foo_simplaylist_mac
//
//  The search strip's style icons (UI/JLSearchStripView.h, display-profiles design A.5, H6), window-less: List, Rows and
//  Grid as one segmented control at the first line's right end, inside the strip, its line's button and the spinner left
//  of it with nothing overlapping; hidden, the line takes the room back; the lit segment follows litStyle, none for a
//  value that is no style; a click hands the clicked style to onStyleClick once; a prompt on the first line wraps short of
//  the icons; the strip's height is the same with them shown. U3-1 P3: a point finds its line; a left-click on a source's
//  line, its text included, hands its tag over once, and one on a notice, a prompt or a button doesn't. U3-1 P6: a
//  right-click on any line, a notice's included, gives the menu's one item with its title, tooltip and check mark, which
//  calls onMenuItem once; off the lines, or with no title, no menu. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/JLSearchStripView.mm
// TEST_FRAMEWORKS: AppKit

#import <AppKit/AppKit.h>
#import "../src/UI/JLSearchStripView.h"
#import "TestHarness.h"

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
                    [JLSearchStripLine lineWithText:@"Elsewhere: 40 tracks" action:nil tag:1],
                    [JLSearchStripLine lineWithText:@"A notice" action:nil tag:-1]];
    CHECK([strip menuForEvent:rightClickAt(strip, NSMakePoint(30, 4 + 10))] == nil, "no title: no menu");
    __block int chosen = 0;
    strip.menuItemTitle = @"Split Local Results (Test)";
    strip.menuItemToolTip = @"Splits Local into Library and Elsewhere.";
    strip.onMenuItem = ^{
        chosen++;
    };
    NSMenu *menu = [strip menuForEvent:rightClickAt(strip, NSMakePoint(30, 4 + 10))];
    CHECK(menu != nil && menu.numberOfItems == 1, "on the first line: the menu, one item");
    NSMenuItem *item = menu.itemArray.firstObject;
    CHECK([item.title isEqualToString:@"Split Local Results (Test)"], "its title");
    CHECK([item.toolTip isEqualToString:@"Splits Local into Library and Elsewhere."], "its tooltip");
    CHECK(item.state == NSControlStateValueOff && item.enabled, "unchecked while off, enabled");
    [menu performActionForItemAtIndex:0];
    CHECK(chosen == 1, "choosing it calls onMenuItem once");
    strip.menuItemOn = YES;
    NSMenu *on = [strip menuForEvent:rightClickAt(strip, NSMakePoint(300, 4 + 20 + 10))];
    CHECK(on != nil && on.itemArray.firstObject.state == NSControlStateValueOn, "on the second line past its text: checked");
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 40 + 10)] != nil, "on a notice too: any line");
    CHECK([strip menuAtPoint:NSMakePoint(30, 2)] == nil, "the padding above: none");
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 60 + 10)] == nil, "below the last line: none");
    CHECK(chosen == 1, "made menus call nothing by themselves");
    strip.lines = @[];
    CHECK([strip menuAtPoint:NSMakePoint(30, 4 + 10)] == nil, "no lines: none");
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        testIcons();
        testPromptFirst();
        testLineClick();
        testMenu();
    }
    TEST_MAIN_END();
}
