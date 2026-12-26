//
//  SimPlaylistStatusPillTests.mm
//  foo_simplaylist_mac
//
//  The status pill (p9s-design section 4, S4, correction C3) with no window and no SDK, over the real playlist view in a
//  borderless scroll view (Tests/ViewFixtures.h) inside a plain root, as the controller stacks them: where it sits (the
//  clip's bottom right, 6 points in, plus the overlay scroller's thickness; after a root resize, a scroller style change,
//  in a flipped root; hidden with no room) with the list's frames untouched; that it asks for a redraw only when its line
//  changes (D5); what it draws, in light and dark, over nothing (as with glass or the shell, where the panel has no fill
//  of its own): the 0.94 fill, the border, the text, the stale text, the state's glyph colour and the bar; in a window never
//  ordered in, composited by CARenderer from the layers, nothing outside its frame through the status trial's lines, the
//  wide storm line, a hide and the narrow line again (P9S-G: no ghost of the wider line past its right edge); the capsule's
//  hit test and what the list gets at its corners; a click, a Control-click and a right-click; the popover's open and
//  close as the delegate hears them, through a test popover that opens with no window, and the press that closed it not
//  opening it again; the pill's hide for lack of room closing an open popover, told once (C3); the panel going away (an
//  ancestor's hide, leaving the window) before the popover closes, and none for the pill's own hide; that neither the pill
//  nor its popover keeps the delegate or each other alive; the wheel and the drags reaching the list; and accessibility.
//  Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistStatusPill.mm src/UI/SimPlaylistStatusPopover.mm
// TEST_DEPS: src/UI/SimPlaylistView.mm src/UI/SimPlaylistView+Rows.mm src/UI/SimPlaylistView+Grid.mm
// TEST_DEPS: src/UI/SimPlaylistView+Links.mm src/UI/SimPlaylistView+Edit.mm src/UI/SimPlaylistTagField.mm
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: src/UI/AlbumArtPlaceholder.mm src/Core/PlaylistLayoutModel.mm src/Core/PlaylistSelectionModel.mm
// TEST_DEPS: src/Core/DecorationStore.mm src/Core/ColumnDefinition.mm
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm
// TEST_FRAMEWORKS: AppKit QuartzCore Metal
// TEST_DEPS: src/Core/GroupLists.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacText.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist

#import "ViewFixtures.h"
#import "TestHarness.h"
#import "../src/UI/SimPlaylistStatusPill.h"
#import "../src/UI/SimPlaylistStatusPopover.h"
#import "../../../shared/UIStyles.h"

#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

#include <algorithm>
#include <cstdio>
#include <string>
#include <vector>

using namespace fixtures;
using simplaylist::status::Icon;
using simplaylist::status::Line;
using simplaylist::status::State;

#pragma mark - Recorders

// What the pill tells its delegate, in order, in one log with what the test popover is asked to do. onWillOpen plays the
// host's part at an open: it gives the items, or hides the pill. onClosed plays it at a close: the rule applied and the
// line read again, inside the close.
@interface PillRecorder : NSObject <SimPlaylistStatusPillDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, copy) void (^onWillOpen)(SimPlaylistStatusPill *pill);
@property (nonatomic, copy) void (^onClosed)(SimPlaylistStatusPill *pill);
@end

@implementation PillRecorder
- (instancetype)init {
    self = [super init];
    if (self) _log = [NSMutableArray array];
    return self;
}
- (void)statusPillWillOpenPopover:(SimPlaylistStatusPill *)pill {
    [_log addObject:@"will"];
    if (_onWillOpen) _onWillOpen(pill);
}
- (void)statusPillPopoverDidClose:(SimPlaylistStatusPill *)pill {
    [_log addObject:@"closed"];
    if (_onClosed) _onClosed(pill);
}
- (void)statusPillPanelDidGoAway:(SimPlaylistStatusPill *)pill {
    [_log addObject:@"gone"];
}
@end

// A popover that opens with no window: AppKit's part replaced, the open flag and the delegate's one close per open the
// class's own.
@interface RecordingPopover : SimPlaylistStatusPopover
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@end

@implementation RecordingPopover
- (BOOL)canPresentRelativeToView:(NSView *)view {
    return !view.isHiddenOrHasHiddenAncestor;
}
- (void)presentRelativeToView:(NSView *)view {
    [_log addObject:@"present"];
}
- (void)dismiss {
    [_log addObject:@"dismiss"];
}
@end

// What AppKit sends the popover when an outside click or Escape closes it.
@interface SimPlaylistStatusPopover (TestAccess)
- (void)popoverDidClose:(NSNotification *)notification;
@end

// Each redraw the pill asks for, counted where it's asked, as a view with no window never reads needsDisplay (D135).
@interface CountingPill : SimPlaylistStatusPill
@property (nonatomic) NSInteger redraws;
@end

@implementation CountingPill
- (void)setNeedsDisplayInRect:(NSRect)rect {
    _redraws++;
    [super setNeedsDisplayInRect:rect];
}
@end

// The list's wheel events, and its delegate's group column resizes and drops.
@interface WheelRecordingView : CountingPlaylistView
@property (nonatomic) NSInteger wheels;
@end

@implementation WheelRecordingView
- (void)scrollWheel:(NSEvent *)event {
    _wheels++;
    [super scrollWheel:event];
}
@end

@interface ListRecorder : FakeViewDelegate
@property (nonatomic) NSInteger widthChanges;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *drops;
@end

@implementation ListRecorder
- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth {
    _widthChanges++;
}
- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex {
    if (!_drops) _drops = [NSMutableArray array];
    [_drops addObject:@(insertionIndex)];
}
@end

@interface FlippedRoot : NSView
@end

@implementation FlippedRoot
- (BOOL)isFlipped {
    return YES;
}
@end

namespace {

// A 600 x 400 root with a 28-point header's room at its top and the list's scroll view under it, 600 x 372, at the
// root's origin, resizing with it, as -layoutHeaderAndScrollView leaves them.
const NSSize kRoot = NSMakeSize(600, 400);
const CGFloat kHeader = 28;

struct PillHost {
    NSView *root = nil;
    HostedView list;
    CountingPill *pill = nil;
    PillRecorder *recorder = nil;
    RecordingPopover *popover = nil;
};

// container, when given, takes the root before the pill is made, as a panel's root is in its window when the host makes
// the pill: the root and the scroll view layer-backed then, as the controller's are.
PillHost pillHost(NSScrollerStyle style = NSScrollerStyleLegacy, bool flipped = false, NSView *container = nil) {
    PillHost host;
    host.root = [[(flipped ? [FlippedRoot class] : [NSView class]) alloc]
        initWithFrame:NSMakeRect(0, 0, kRoot.width, kRoot.height)];
    host.list = hostedView(NSMakeSize(kRoot.width, kRoot.height - kHeader), settings(), [WheelRecordingView class]);
    host.list.delegate = [[ListRecorder alloc] init];
    host.list.view.delegate = host.list.delegate;
    [host.list.view applyDisplayLayout:fixtures::flatLayout(100)];
    host.list.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    host.list.scrollView.scrollerStyle = style;
    if (flipped) [host.list.scrollView setFrameOrigin:NSMakePoint(0, kHeader)];
    [host.root addSubview:host.list.scrollView];
    if (container) {
        host.root.wantsLayer = YES;
        host.list.scrollView.wantsLayer = YES;
        [container addSubview:host.root];
    }
    host.pill = [CountingPill pillAboveScrollView:host.list.scrollView forwardingTo:host.list.view];
    host.recorder = [[PillRecorder alloc] init];
    host.pill.delegate = host.recorder;
    host.popover = [[RecordingPopover alloc] init];
    host.popover.log = host.recorder.log;
    host.pill.popover = host.popover;
    // AppKit's own redraw requests as the pill joins the root (layer backing, appearance) aren't the pill's.
    host.pill.redraws = 0;
    return host;
}

Line line(const char *text, uint32_t done = 0, uint32_t total = 0, Icon icon = Icon::None, State state = State::Running) {
    Line l;
    l.text = text;
    l.done = done;
    l.total = total;
    l.icon = icon;
    l.state = state;
    return l;
}

CGFloat overlayThickness(NSScrollView *scrollView) {
    return scrollView.scrollerStyle == NSScrollerStyleOverlay
               ? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleOverlay]
               : 0;
}

// What pillFrame says for the scroll view's clip in an unflipped root at its origin, with the pill's own width.
NSRect expectedFrame(const PillHost &host) {
    const NSRect clip = [host.root convertRect:host.list.scrollView.contentView.frame fromView:host.list.scrollView];
    const auto frame = simplaylist::status::pillFrame({NSMinX(clip), NSMinY(clip), NSWidth(clip), NSHeight(clip)},
                                                      host.pill.naturalWidth, overlayThickness(host.list.scrollView));
    return frame ? NSMakeRect(frame->x, frame->y, frame->width, frame->height) : NSZeroRect;
}

std::string logText(NSArray<NSString *> *log) {
    return [log componentsJoinedByString:@" "].UTF8String;
}

bool sameLog(NSArray<NSString *> *log, NSArray<NSString *> *want) {
    return [log isEqualToArray:want];
}

const char *appearanceLabel(NSAppearanceName name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] ? "dark" : "light";
}

// A colour drawn with source-over onto a premultiplied pixel, as a fill or a stroke lands on what was drawn before.
RGBA over(RGBA source, RGBA destination) {
    const double a = source.a / 255.0;
    RGBA out;
    out.r = (int)std::lround(source.r * a + destination.r * (1 - a));
    out.g = (int)std::lround(source.g * a + destination.g * (1 - a));
    out.b = (int)std::lround(source.b * a + destination.b * (1 - a));
    out.a = (int)std::lround(source.a + destination.a * (1 - a));
    return out;
}

// The pill's fill as the bitmap holds it: the header background at 0.94, premultiplied, over nothing. The 0.94 is
// applied here: a catalog colour given an alpha outside a draw resolves with the app's appearance, not the one drawn
// with, which is why the pill makes it inside -drawRect:.
RGBA fillPixel(NSAppearanceName appearance) {
    RGBA base = resolved(fb2k_ui::headerBackgroundColor(fb2k_ui::AccentMode::None), appearance);
    base.a = (int)std::lround(base.a * 0.94);
    return over(base, RGBA{});
}

bool samePixel(RGBA a, RGBA b, int tolerance) {
    return sameRGB(a, b, tolerance) && std::abs(a.a - b.a) <= tolerance;
}

NSEvent *mouseEvent(NSEventType type, NSPoint rootPoint, NSEventModifierFlags modifiers, NSTimeInterval timestamp = 0) {
    return [NSEvent mouseEventWithType:type
                              location:rootPoint
                         modifierFlags:modifiers
                             timestamp:timestamp
                          windowNumber:0
                               context:nil
                           eventNumber:0
                            clickCount:1
                              pressure:1];
}

NSPoint centreInRoot(const PillHost &host) {
    return NSMakePoint(NSMidX(host.pill.frame), NSMidY(host.pill.frame));
}

#pragma mark - Placement

void testCreatedHidden() {
    g_context = "created";
    PillHost host = pillHost();
    CHECK(host.pill.superview == host.root, "the pill is in the root");
    NSArray<NSView *> *subviews = host.root.subviews;
    CHECK_EQ([subviews indexOfObject:host.pill], [subviews indexOfObject:host.list.scrollView] + 1,
             "directly above the scroll view");
    CHECK(host.pill.hidden, "hidden until a line shows");
    CHECK_EQ(host.pill.autoresizingMask, NSViewMinXMargin | NSViewMaxYMargin, "kept at the root's bottom right");
    CHECK([[NSSet setWithArray:host.pill.registeredDraggedTypes]
              isEqualToSet:[NSSet setWithArray:host.list.view.registeredDraggedTypes]],
          "the list's dragged types");
    CHECK(host.list.view.registeredDraggedTypes.count > 0, "which it has");
    CHECK(!host.pill.showsLine, "no line");

    NSScrollView *loose = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    CHECK([SimPlaylistStatusPill pillAboveScrollView:loose forwardingTo:host.list.view] == nil,
          "none for a scroll view with no superview");
}

void testShowPlaces() {
    for (NSScrollerStyle style : {NSScrollerStyleLegacy, NSScrollerStyleOverlay}) {
        g_context = style == NSScrollerStyleLegacy ? "show, legacy scrollers" : "show, overlay scrollers";
        PillHost host = pillHost(style);
        const NSRect scrollBefore = host.list.scrollView.frame;
        const NSRect clipBefore = host.list.scrollView.contentView.bounds;
        const NSRect docBefore = host.list.view.frame;

        [host.pill showLine:line("Probe 3/10") stale:NO];
        CHECK(!host.pill.hidden, "shown");
        CHECK(host.pill.showsLine, "with a line");
        const CGFloat inset = 6 + overlayThickness(host.list.scrollView);
        if (style == NSScrollerStyleOverlay) CHECK(inset > 6, "the overlay scroller has a thickness");
        CHECK_DOUBLE_EQ(NSMaxX(host.pill.frame), kRoot.width - inset, "6 points in from the clip's right, and the overlay");
        CHECK_DOUBLE_EQ(NSMinY(host.pill.frame), inset, "and from its bottom");
        CHECK_DOUBLE_EQ(NSHeight(host.pill.frame), 20, "20 points high");
        CHECK_DOUBLE_EQ(NSWidth(host.pill.frame), std::ceil(host.pill.naturalWidth), "as wide as the line wants");
        CHECK(NSWidth(host.pill.frame) > 40 && NSWidth(host.pill.frame) < 120, "a short line's width");
        CHECK(NSEqualRects(host.pill.frame, expectedFrame(host)), "pillFrame's frame");

        CHECK(NSEqualRects(host.list.scrollView.frame, scrollBefore), "scroll_same");
        CHECK(NSEqualRects(host.list.scrollView.contentView.bounds, clipBefore), "clip_same");
        CHECK(NSEqualRects(host.list.view.frame, docBefore), "doc_same");
    }
}

void testFollowsTheClip() {
    g_context = "root resize";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    const CGFloat width = NSWidth(host.pill.frame);
    [host.root setFrameSize:NSMakeSize(800, 500)];
    CHECK_DOUBLE_EQ(NSWidth(host.list.scrollView.contentView.frame), 800, "the clip took the width");
    CHECK_DOUBLE_EQ(NSMaxX(host.pill.frame), 794, "the pill at the new right edge, moved once");
    CHECK_DOUBLE_EQ(NSMinY(host.pill.frame), 6, "and at the bottom");
    CHECK_DOUBLE_EQ(NSWidth(host.pill.frame), width, "at its width");

    g_context = "the clip's own frame change";
    [host.list.scrollView setFrameSize:NSMakeSize(700, 472)];
    CHECK_DOUBLE_EQ(NSMaxX(host.pill.frame), 694, "the pill follows the clip, not the root");

    g_context = "scroller style";
    host.list.scrollView.scrollerStyle = NSScrollerStyleLegacy;
    [host.pill place];
    const NSRect legacy = host.pill.frame;
    CHECK(NSEqualRects(legacy, expectedFrame(host)), "legacy: no overlay inset");
    host.list.scrollView.scrollerStyle = NSScrollerStyleOverlay;
    [host.pill place];
    CHECK(NSEqualRects(host.pill.frame, expectedFrame(host)), "overlay: inset by its thickness");
    CHECK(!NSEqualRects(host.pill.frame, legacy), "which moves it");

    // The style changed with no notice, then the system's notice: placed for the scroll view's style after it.
    host.list.scrollView.scrollerStyle = NSScrollerStyleLegacy;
    [host.pill place];
    host.list.scrollView.scrollerStyle = NSScrollerStyleOverlay;
    [[NSNotificationCenter defaultCenter] postNotificationName:NSPreferredScrollerStyleDidChangeNotification object:nil];
    CHECK(NSEqualRects(host.pill.frame, expectedFrame(host)), "placed again on the preferred style's notice");
}

void testNoRoom() {
    g_context = "no room";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    [host.root setFrameSize:NSMakeSize(150, 400)];
    CHECK(host.pill.hidden, "a clip narrower than 160 hides it");
    CHECK(host.pill.showsLine, "with its line kept");
    [host.root setFrameSize:NSMakeSize(600, 400)];
    CHECK(!host.pill.hidden, "back with the room");
    CHECK(NSEqualRects(host.pill.frame, expectedFrame(host)), "where pillFrame says");
    [host.root setFrameSize:NSMakeSize(600, kHeader + 59)];
    CHECK(host.pill.hidden, "a clip lower than 60 hides it");
    [host.root setFrameSize:NSMakeSize(600, kHeader + 60)];
    CHECK(!host.pill.hidden, "60 is enough");
    CHECK(host.recorder.log.count == 0, ("no hide of its own is the panel's: " + logText(host.recorder.log)).c_str());
}

// C3: the pill hiding itself for lack of room closes an open popover, which the host can't see (the panel still reads as
// visible): the delegate hears the close once, as for any other, and nothing closes twice.
void testNoRoomClosesThePopover() {
    const struct {
        const char *what;
        NSSize size;
    } cramped[] = {{"no room, the popover open: too narrow", NSMakeSize(150, 400)},
                   {"no room, the popover open: too low", NSMakeSize(600, kHeader + 59)}};
    for (const auto &c : cramped) {
        g_context = c.what;
        PillHost host = pillHost();
        [host.pill showLine:line("Probe 3/10") stale:NO];
        [host.pill openPopover];
        CHECK(host.pill.popoverShown, "open");
        [host.recorder.log removeAllObjects];
        __block int reread = 0;
        host.recorder.onClosed = ^(SimPlaylistStatusPill *pill) {
            [pill showLine:line("Probe 3/10") stale:NO];
            reread++;
        };
        [host.root setFrameSize:c.size];
        CHECK(host.pill.hidden, "hidden for lack of room");
        CHECK(!host.pill.popoverShown, "its popover closed");
        CHECK(sameLog(host.recorder.log, @[@"dismiss", @"closed"]),
              ("dismissed once, the host told once, and no gone: " + logText(host.recorder.log)).c_str());
        CHECK_EQ(reread, 1, "the host read again inside the close");
        CHECK(host.pill.hidden, "and the pill it showed the line on again stays hidden");
        CHECK(host.pill.showsLine, "with its line kept");
        host.recorder.onClosed = nil;

        [host.root setFrameSize:NSMakeSize(c.size.width - 10, c.size.height - 10)];
        [host.pill closePopover];
        CHECK(host.recorder.log.count == 2, ("less room still, and a close: nothing more: " +
                                             logText(host.recorder.log)).c_str());
        [host.root setFrameSize:kRoot];
        CHECK(!host.pill.hidden, "back with the room");
        CHECK(!host.pill.popoverShown, "the popover still closed");
        [host.pill hidePill];
        CHECK(host.recorder.log.count == 2, ("a hide of a pill with no popover: nothing more: " +
                                             logText(host.recorder.log)).c_str());

        [host.pill showLine:line("Probe 3/10") stale:NO];
        [host.recorder.log removeAllObjects];
        [host.pill openPopover];
        CHECK(sameLog(host.recorder.log, @[@"will", @"present"]), ("it opens again: " + logText(host.recorder.log)).c_str());
        [host.pill closePopover];
    }
}

void testWidths() {
    g_context = "widths";
    PillHost host = pillHost();
    std::string longText(400, 'x');
    [host.pill showLine:line(longText.c_str()) stale:NO];
    CHECK_DOUBLE_EQ(NSWidth(host.pill.frame), 320, "a long line stops at 320");
    CHECK([host.pill.toolTip isEqualToString:@(longText.c_str())], "the whole text in the tooltip");
    [host.root setFrameSize:NSMakeSize(400, 400)];
    CHECK_DOUBLE_EQ(NSWidth(host.pill.frame), 240, "or at 0.6 of a narrower clip");

    [host.pill showLine:line("", 0, 0, Icon::Check, State::Succeeded) stale:NO];
    CHECK(NSWidth(host.pill.frame) >= 20, "a glyph alone keeps the capsule's round ends");
    CHECK(host.pill.toolTip == nil, "and no tooltip");

    [host.pill showLine:line("", 2, 5) stale:NO];
    CHECK_DOUBLE_EQ(host.pill.naturalWidth, 64, "a bar alone keeps 48 points of bar");
}

void testFlippedRoot() {
    g_context = "flipped root";
    PillHost host = pillHost(NSScrollerStyleLegacy, true);
    CHECK_EQ(host.pill.autoresizingMask, NSViewMinXMargin | NSViewMinYMargin, "kept at the bottom of a flipped root");
    [host.pill showLine:line("Probe 3/10") stale:NO];
    CHECK_DOUBLE_EQ(NSMaxY(host.pill.frame), kRoot.height - 6, "6 points above the bottom, y growing down");
    CHECK_DOUBLE_EQ(NSMaxX(host.pill.frame), kRoot.width - 6, "and in from the right");
}

#pragma mark - Redraws (D5)

void testRedrawsOnChange() {
    g_context = "redraws";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10", 3, 10) stale:NO];
    CHECK_EQ(host.pill.redraws, 1, "the first line: one redraw");
    host.pill.redraws = 0;
    [host.pill showLine:line("Probe 3/10", 3, 10) stale:NO];
    CHECK_EQ(host.pill.redraws, 0, "the same line: none");
    [host.pill showLine:line("Probe 3/10", 3, 10) stale:YES];
    CHECK_EQ(host.pill.redraws, 1, "stale: one");
    host.pill.redraws = 0;
    [host.pill showLine:line("Probe 4/10", 4, 10) stale:NO];
    CHECK_EQ(host.pill.redraws, 1, "a new line: one");
    host.pill.redraws = 0;
    [host.pill showLine:line("Probe 4/10 and a good deal more", 4, 10) stale:NO];
    CHECK_EQ(host.pill.redraws, 1, "a wider one: still one");
    host.pill.redraws = 0;
    [host.pill showLine:line("Probe 4/10 and a good deal more", 4, 10, Icon::Warning) stale:NO];
    CHECK_EQ(host.pill.redraws, 1, "an icon: one");
    host.pill.redraws = 0;

    [host.pill hidePill];
    CHECK(host.pill.hidden, "hidden");
    [host.pill showLine:line("Probe 4/10 and a good deal more", 4, 10, Icon::Warning) stale:NO];
    CHECK(!host.pill.hidden, "shown again");
    CHECK_EQ(host.pill.redraws, 0, "with the line it had: no redraw");

    [host.root setFrameSize:NSMakeSize(600, 500)];
    CHECK_EQ(host.pill.redraws, 0, "a move: none");
    [host.root setFrameSize:NSMakeSize(300, 500)];
    CHECK_EQ(host.pill.redraws, 1, "a clip narrow enough to cap its width: one");
    host.pill.redraws = 0;

    [host.pill viewDidChangeEffectiveAppearance];
    CHECK_EQ(host.pill.redraws, 1, "a change of appearance: one");
}

#pragma mark - Drawing

void testDrawing() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("draw, running, ") + appearanceLabel(appearance);
        PillHost host = pillHost();
        [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
        const NSRect bounds = host.pill.bounds;
        const CGFloat w = NSWidth(bounds);
        const Bitmap bitmap = drawSlice(host.pill, bounds, appearance);
        const RGBA fill = fillPixel(appearance);
        const RGBA separator = resolved(fb2k_ui::separatorColor(), appearance);

        CHECK(bitmap.at(0, 0).a == 0, "the frame's corner is outside the capsule: nothing");
        CHECK(bitmap.at(w - 1, 19).a == 0, "nor at the other corner");
        CHECK(samePixel(bitmap.at(w - 4, 9), fill, 2), "the header background at 0.94, over nothing (glass, shell)");
        CHECK(samePixel(bitmap.at(w / 2, 0), over(separator, fill), 3), "a 1-point separator border at the top");
        CHECK(samePixel(bitmap.at(w / 2, 19), over(separator, fill), 3), "and at the bottom");

        // The bar: x 8 to w - 8, y 15 to 17; 3/10 of it filled.
        const RGBA accent = resolved(fb2k_ui::accentColor(), appearance);
        CHECK(samePixel(bitmap.at(9, 16), over(accent, fill), 3), "the bar's fill, in the accent colour");
        CHECK(samePixel(bitmap.at(w - 10, 16), over(separator, fill), 3), "its track, in the separator colour");
        CHECK(samePixel(bitmap.at(w - 4, 13), fill, 2), "nothing just above the bar in the padding");
        CHECK(samePixel(bitmap.at(w / 2, 18), fill, 2), "nor below it");

        // The glyph from x 8, then the text: ink in each, all above the bar. The right padding's middle, clear of the
        // round end's border, has none.
        CHECK(inkCount(bitmap, 8, 1, 18, 14, fill, 30) > 5, "the glyph's ink");
        CHECK(inkCount(bitmap, 22, 1, w - 8, 14, fill, 30) > 40, "the text's ink");
        CHECK(inkCount(bitmap, w - 7, 6, w - 3, 14, fill, 4) == 0, "none in the right padding");

        const Bitmap again = drawSlice(host.pill, bounds, appearance);
        CHECK(again.bytes == bitmap.bytes, "the same bytes twice");

        g_context = std::string("draw, no bar, ") + appearanceLabel(appearance);
        [host.pill showLine:line("Probe") stale:NO];
        const Bitmap plain = drawSlice(host.pill, host.pill.bounds, appearance);
        CHECK(samePixel(plain.at(9, 16), fill, 2), "no bar with no total");
        CHECK(inkCount(plain, 8, 15, NSWidth(host.pill.bounds) - 8, 18, fill, 30) < 6,
              "the text centres in the pill, so little reaches the bar's band");
    }
}

#pragma mark - Nothing left outside the pill

// Every view in the window drawn and committed, as a pass of the run loop leaves them.
void commitWindow(NSWindow *window) {
    [window displayIfNeeded];
    [CATransaction flush];
}

// root's layer tree as the window server composites it: CARenderer draws it into a Metal texture from what each layer holds
// (the backing stores AppKit drew), at a point a pixel, row 0 at the top, premultiplied RGBA. renderInContext: can't show a
// pixel a backing store kept, as it has each view draw itself again. CARenderer takes root's layer from the window's tree
// while it draws and gives it back after; empty with no Metal device.
std::vector<uint8_t> composited(NSView *root) {
    static id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    static id<MTLCommandQueue> queue = [device newCommandQueue];
    const int width = (int)NSWidth(root.bounds), height = (int)NSHeight(root.bounds);
    if (!device || !queue || width <= 0 || height <= 0) return {};
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                          width:(NSUInteger)width
                                                                                         height:(NSUInteger)height
                                                                                      mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    CARenderer *renderer = [CARenderer rendererWithMTLTexture:texture options:@{kCARendererMetalCommandQueue: queue}];
    renderer.layer = root.layer;
    renderer.bounds = CGRectMake(0, 0, width, height);
    [CATransaction flush];
    [renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:nullptr];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
    renderer.layer = nil;
    // The renderer's work went on queue: a buffer committed after it ends after it.
    id<MTLCommandBuffer> after = [queue commandBuffer];
    [after commit];
    [after waitUntilCompleted];
    const size_t rowBytes = (size_t)width * 4;
    std::vector<uint8_t> upward((size_t)height * rowBytes), out((size_t)height * rowBytes);
    [texture getBytes:upward.data() bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)width,
                                                                                    (NSUInteger)height) mipmapLevel:0];
    // The texture's row 0 is the layer's y 0, its bottom.
    for (int y = 0; y < height; y++) {
        std::copy_n(upward.data() + (size_t)(height - 1 - y) * rowBytes, rowBytes, out.data() + (size_t)y * rowBytes);
    }
    return out;
}

// How many of render's pixels inside (or outside) rect, in the unflipped root's points, differ from base's.
int pixelsDiffering(const std::vector<uint8_t> &render, const std::vector<uint8_t> &base, NSSize size, NSRect rect,
                    bool inside) {
    const int width = (int)size.width, height = (int)size.height;
    if (render.size() != base.size() || render.size() != (size_t)width * (size_t)height * 4) return -1;
    int count = 0;
    for (int row = 0; row < height; row++) {
        for (int x = 0; x < width; x++) {
            const NSPoint centre = NSMakePoint(x + 0.5, height - row - 0.5);
            if (NSPointInRect(centre, rect) != inside) continue;
            const size_t at = ((size_t)row * (size_t)width + (size_t)x) * 4;
            for (int c = 0; c < 4; c++) {
                if (std::abs(render[at + c] - base[at + c]) > 2) {
                    count++;
                    break;
                }
            }
        }
    }
    return count;
}

// The status trial's lines in a window never ordered in, as the layers composite them: "Probe 3/10" shown, the storm's
// wider counts to "Probe 150/150" with its full bar, that line stale, hidden, then "Probe 3/10" again. Outside the pill's
// frame every pixel is what the panel showed with no pill. On macOS 14 and later a view doesn't clip to its bounds unless
// told (clipsToBounds), and AppKit backs one that draws with a content layer wider than the view, for what it might draw
// past its edges; a pill that shrank, right-anchored so its origin moved right, kept its earlier, wider drawing in that
// layer past its new right edge: the trial's images showed "50" and a full bar there, after the narrow line.
void testNothingOutsideItsFrame() {
    g_context = "nothing outside the pill, composited";
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kRoot.width, kRoot.height)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.contentView.wantsLayer = YES;
    // Overlay scrollers, as the panels have: the pill sits their thickness in, so there's room past its right edge.
    PillHost host = pillHost(NSScrollerStyleOverlay, false, window.contentView);
    commitWindow(window);
    const std::vector<uint8_t> base = composited(host.root);
    CHECK(!base.empty(), "a Metal device to composite with");
    if (base.empty()) return;

    const NSSize size = host.root.bounds.size;
    const auto look = [&](const char *step) {
        commitWindow(window);
        const std::vector<uint8_t> now = composited(host.root);
        const NSRect frame = host.pill.hidden ? NSZeroRect : host.pill.frame;
        CHECK_EQ(pixelsDiffering(now, base, size, frame, false), 0,
                 (std::string(step) + ": outside the pill's frame, as with no pill").c_str());
        if (!host.pill.hidden) {
            CHECK(pixelsDiffering(now, base, size, frame, true) > 100, (std::string(step) + ": the pill drawn").c_str());
        }
    };
    [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
    look("Probe 3/10");
    const CGFloat narrow = NSWidth(host.pill.frame);
    for (uint32_t i = 1; i <= 150; i++) {
        char text[32];
        snprintf(text, sizeof text, "Probe %03u/150", i);
        [host.pill showLine:line(text, i, 150, Icon::CircleLeftHalf) stale:NO];
        if (i == 1 || i == 150) {
            look(text);
        } else {
            commitWindow(window);
        }
    }
    CHECK(NSWidth(host.pill.frame) > narrow + 10, "the storm's line is wider");
    [host.pill showLine:line("Probe 150/150", 150, 150, Icon::CircleLeftHalf) stale:YES];
    look("stale");
    [host.pill hidePill];
    look("hidden");
    [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
    CHECK_DOUBLE_EQ(NSWidth(host.pill.frame), narrow, "narrow again");
    look("Probe 3/10 again, after the hide");
    [host.pill hidePill];
    commitWindow(window);
    [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
    look("the same line shown again, with no redraw");

    g_context = "shrinking while shown, composited";
    [host.pill showLine:line("Probe 150/150", 150, 150, Icon::CircleLeftHalf) stale:NO];
    look("wide");
    [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
    look("narrow");
    [window close];
}

// The darkest (light) or brightest (dark) the text's ink gets, by the sum of its channels.
int textExtreme(const Bitmap &bitmap, CGFloat x0, CGFloat x1, bool dark) {
    int extreme = dark ? 0 : 3 * 255;
    for (CGFloat y = 1; y < 14; y++) {
        for (CGFloat x = x0; x < x1; x++) {
            const RGBA p = bitmap.at(x, y);
            const int sum = p.r + p.g + p.b;
            extreme = dark ? std::max(extreme, sum) : std::min(extreme, sum);
        }
    }
    return extreme;
}

void testStaleText() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("stale, ") + appearanceLabel(appearance);
        const bool dark = [appearance isEqualToString:NSAppearanceNameDarkAqua];
        PillHost host = pillHost();
        [host.pill showLine:line("Probe 3/10") stale:NO];
        const CGFloat w = NSWidth(host.pill.bounds);
        const int fresh = textExtreme(drawSlice(host.pill, host.pill.bounds, appearance), 8, w - 8, dark);
        [host.pill showLine:line("Probe 3/10") stale:YES];
        const int stale = textExtreme(drawSlice(host.pill, host.pill.bounds, appearance), 8, w - 8, dark);
        CHECK(dark ? stale < fresh - 30 : stale > fresh + 30, "a stale line's text is dimmer: secondary text");
    }
}

// The most a pixel in the glyph's slot leans to one channel over the other two.
int lean(const Bitmap &bitmap, int channel) {
    int most = -255;
    for (CGFloat y = 1; y < 19; y++) {
        for (CGFloat x = 8; x < 20; x++) {
            const RGBA p = bitmap.at(x, y);
            const int c[3] = {p.r, p.g, p.b};
            most = std::max(most, c[channel] - std::max(c[(channel + 1) % 3], c[(channel + 2) % 3]));
        }
    }
    return most;
}

void testGlyphColours() {
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        g_context = std::string("glyph colours, ") + appearanceLabel(appearance);
        PillHost host = pillHost();
        [host.pill showLine:line("Done", 0, 0, Icon::Check, State::Succeeded) stale:NO];
        CHECK(lean(drawSlice(host.pill, host.pill.bounds, appearance), 1) > 40, "succeeded: green");
        [host.pill showLine:line("Failed", 0, 0, Icon::Cross, State::Failed) stale:NO];
        CHECK(lean(drawSlice(host.pill, host.pill.bounds, appearance), 0) > 60, "failed: red");
        [host.pill showLine:line("Running", 0, 0, Icon::CircleLeftHalf, State::Running) stale:NO];
        const Bitmap running = drawSlice(host.pill, host.pill.bounds, appearance);
        CHECK(lean(running, 0) < 15 && lean(running, 1) < 15, "running: secondary text, no tint");
        [host.pill showLine:line("Unknown icon", 0, 0, Icon::None, State::Running) stale:NO];
        const Bitmap none = drawSlice(host.pill, host.pill.bounds, appearance);
        const RGBA fill = fillPixel(appearance);
        CHECK(inkCount(none, 8, 2, 12, 14, fill, 30) > 0, "no glyph: the text starts at the padding");

        g_context = std::string("bar colours, ") + appearanceLabel(appearance);
        [host.pill showLine:line("Done 10/10", 10, 10, Icon::Check, State::Succeeded) stale:NO];
        const Bitmap done = drawSlice(host.pill, host.pill.bounds, appearance);
        CHECK(samePixel(done.at(9, 16), over(resolved([NSColor systemGreenColor], appearance), fill), 3),
              "an ended bar: green once succeeded");
        CHECK(samePixel(done.at(NSWidth(host.pill.bounds) - 9, 16),
                        over(resolved([NSColor systemGreenColor], appearance), fill), 3),
              "full at 10/10");
        [host.pill showLine:line("Failed 2/10", 2, 10, Icon::Cross, State::Failed) stale:NO];
        CHECK(samePixel(drawSlice(host.pill, host.pill.bounds, appearance).at(9, 16),
                        over(resolved([NSColor systemRedColor], appearance), fill), 3),
              "red once failed");
    }
}

#pragma mark - The mouse

void testHitTest() {
    g_context = "hit test";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    const NSRect frame = host.pill.frame;
    const NSPoint centre = centreInRoot(host);
    const NSPoint corner = NSMakePoint(NSMinX(frame) + 1, NSMinY(frame) + 1);
    const NSPoint end = NSMakePoint(NSMaxX(frame) - 3, NSMidY(frame));
    CHECK([host.pill hitTest:centre] == host.pill, "the capsule's middle is the pill's");
    CHECK([host.pill hitTest:end] == host.pill, "and its round end");
    CHECK([host.pill hitTest:corner] == nil, "its frame's corner isn't");
    CHECK([host.pill hitTest:NSMakePoint(NSMinX(frame) - 2, NSMidY(frame))] == nil, "nor what's beside it");
    CHECK([host.root hitTest:centre] == host.pill, "in the root, the middle goes to the pill");
    CHECK([[host.root hitTest:corner] isDescendantOf:host.list.scrollView], "corner=list");
    [host.pill hidePill];
    CHECK([host.pill hitTest:centre] == nil, "a hidden pill takes nothing");
    CHECK([[host.root hitTest:centre] isDescendantOf:host.list.scrollView], "the list does");

    CHECK(!host.pill.acceptsFirstResponder, "never first responder");
    CHECK(!host.pill.mouseDownCanMoveWindow, "a press doesn't move the window");
}

void testClicks() {
    g_context = "click";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    __block int itemsGiven = 0;
    host.recorder.onWillOpen = ^(SimPlaylistStatusPill *pill) {
        std::vector<simplaylist::status::Item> items(3);
        [pill setPopoverItems:items];
        itemsGiven++;
    };
    [host.pill mouseDown:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), 0)];
    CHECK(sameLog(host.recorder.log, @[@"will", @"present"]), ("the host hears it, then it opens: " +
                                                                logText(host.recorder.log)).c_str());
    CHECK(host.pill.popoverShown, "open");
    CHECK_EQ(itemsGiven, 1, "the host gave the items before it opened");
    CHECK_EQ(host.popover.rows.count, 3, "and the popover has them");

    [host.recorder.log removeAllObjects];
    [host.pill mouseDown:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), 0)];
    CHECK(host.recorder.log.count == 0, "open already: nothing");

    [host.pill closePopover];
    CHECK(sameLog(host.recorder.log, @[@"dismiss", @"closed"]), ("a close: " + logText(host.recorder.log)).c_str());
    CHECK(!host.pill.popoverShown, "closed");
    [host.recorder.log removeAllObjects];
    [host.pill closePopover];
    CHECK(host.recorder.log.count == 0, "closed already: nothing");

    g_context = "Control-click and right-click";
    [host.pill mouseDown:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), NSEventModifierFlagControl)];
    [host.pill rightMouseDown:mouseEvent(NSEventTypeRightMouseDown, centreInRoot(host), 0)];
    CHECK(host.recorder.log.count == 0, "do nothing");
    CHECK([host.pill menuForEvent:mouseEvent(NSEventTypeRightMouseDown, centreInRoot(host), 0)] == nil, "no menu");

    g_context = "an outside click closes it";
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    [host.popover popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:nil]];
    CHECK(sameLog(host.recorder.log, @[@"closed"]), ("told once: " + logText(host.recorder.log)).c_str());
    [host.popover popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:nil]];
    CHECK_EQ(host.recorder.log.count, 1, "and only once");

    g_context = "the press that closed it";
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    // AppKit closes a transient popover at a press outside it, the pill's included, with that press as the current
    // event, then hands the press to the pill. The current event is set as AppKit sets it: the press, dequeued.
    [NSApp postEvent:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), 0, 1000.5) atStart:YES];
    NSEvent *press = [NSApp nextEventMatchingMask:NSEventMaskAny
                                        untilDate:[NSDate distantPast]
                                           inMode:NSDefaultRunLoopMode
                                          dequeue:YES];
    CHECK(press != nil && NSApp.currentEvent == press && press.timestamp == 1000.5, "the press is the current event");
    [host.popover popoverDidClose:[NSNotification notificationWithName:NSPopoverDidCloseNotification object:nil]];
    [host.pill mouseDown:press];
    CHECK(sameLog(host.recorder.log, @[@"closed"]), ("closed by it, not opened again: " +
                                                     logText(host.recorder.log)).c_str());
    CHECK(!host.pill.popoverShown, "so a click on the pill closes its popover");
    [host.pill mouseDown:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), 0, 1001)];
    CHECK(host.pill.popoverShown, "the next click opens it");
    [host.pill closePopover];
    [host.pill mouseDown:mouseEvent(NSEventTypeLeftMouseDown, centreInRoot(host), 0, 1001)];
    CHECK(host.pill.popoverShown, "a close at another moment holds back no later click");
    [host.pill closePopover];

    g_context = "hide with it open";
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    [host.pill hidePill];
    CHECK(sameLog(host.recorder.log, @[@"dismiss", @"closed"]), ("closed, and no gone: " +
                                                                  logText(host.recorder.log)).c_str());
    CHECK(host.pill.hidden, "hidden");
    [host.recorder.log removeAllObjects];
    [host.pill openPopover];
    CHECK(host.recorder.log.count == 0, "a hidden pill opens nothing");

    g_context = "the host hides it as it opens";
    [host.pill showLine:line("Probe 3/10") stale:NO];
    host.recorder.onWillOpen = ^(SimPlaylistStatusPill *pill) {
        [pill hidePill];
    };
    [host.pill openPopover];
    CHECK(sameLog(host.recorder.log, @[@"will", @"closed"]), ("the close it was promised, nothing shown: " +
                                                               logText(host.recorder.log)).c_str());
    CHECK(!host.pill.popoverShown, "not open");
}

void testRealPopoverNeedsAWindow() {
    g_context = "AppKit's popover, no window";
    PillHost host = pillHost();
    host.pill.popover = nil;
    CHECK(host.pill.popover != nil && ![host.pill.popover isKindOfClass:[RecordingPopover class]],
          "nil puts the pill's own popover back");
    [host.pill showLine:line("Probe 3/10") stale:NO];
    [host.pill openPopover];
    CHECK(host.recorder.log.count == 0, "with no window it doesn't open, and the host hears nothing");
    CHECK(!host.pill.popoverShown, "not open");
    CHECK(!host.pill.accessibilityPerformPress, "a press says it did nothing");
}

#pragma mark - The panel going away (C3)

void testAncestorHide() {
    g_context = "an ancestor hidden";
    PillHost host = pillHost();
    NSView *outer = [[NSView alloc] initWithFrame:host.root.frame];
    [outer addSubview:host.root];
    [host.pill showLine:line("Probe 3/10") stale:NO];
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    host.root.hidden = YES;
    CHECK(sameLog(host.recorder.log, @[@"gone", @"dismiss", @"closed"]),
          ("gone, before the popover closes: " + logText(host.recorder.log)).c_str());
    CHECK(!host.pill.popoverShown, "closed");
    [host.recorder.log removeAllObjects];
    host.root.hidden = NO;
    CHECK(host.recorder.log.count == 0, "an unhide: nothing");

    outer.hidden = YES;
    CHECK(sameLog(host.recorder.log, @[@"gone"]), ("a hide further up, the popover closed: " +
                                                   logText(host.recorder.log)).c_str());
    outer.hidden = NO;
    [host.recorder.log removeAllObjects];

    g_context = "the pill's own hide";
    [host.pill hidePill];
    CHECK(host.recorder.log.count == 0, "isn't the panel's");
    host.root.hidden = YES;
    CHECK(host.recorder.log.count == 0, "and a hidden pill's panel hiding says nothing");
    host.root.hidden = NO;
}

void testLeavingTheWindow() {
    g_context = "leaving the window";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    // AppKit's two calls as a panel leaves its window; with no window here, sent as AppKit sends them.
    [host.pill viewWillMoveToWindow:nil];
    [host.pill viewDidMoveToWindow];
    CHECK(sameLog(host.recorder.log, @[@"gone", @"dismiss", @"closed"]),
          ("gone once, then closed: " + logText(host.recorder.log)).c_str());

    g_context = "to another window";
    [host.pill openPopover];
    [host.recorder.log removeAllObjects];
    // A window never ordered in, only as the argument AppKit would pass.
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                  styleMask:NSWindowStyleMaskBorderless
                                                    backing:NSBackingStoreBuffered
                                                      defer:YES];
    other.releasedWhenClosed = NO;
    [host.pill viewWillMoveToWindow:other];
    CHECK(sameLog(host.recorder.log, @[@"dismiss", @"closed"]), ("the popover closes, the panel stays: " +
                                                                  logText(host.recorder.log)).c_str());
}

// Each host made inside a pool of its own, so nothing a test's own calls autoreleased keeps an object alive past it.
void testNothingRetained() {
    g_context = "the delegate isn't retained";
    __weak PillRecorder *weakRecorder = nil;
    __weak SimPlaylistStatusPill *weakPill = nil;
    RecordingPopover *popover = nil;
    @autoreleasepool {
        PillHost host = pillHost();
        [host.pill showLine:line("Probe 3/10") stale:NO];
        @autoreleasepool {
            PillRecorder *recorder = [[PillRecorder alloc] init];
            recorder.log = host.recorder.log;
            weakRecorder = recorder;
            host.pill.delegate = recorder;
            host.recorder = nil;
            [host.pill openPopover];
            CHECK(host.pill.popoverShown, "open, through it");
        }
        CHECK(weakRecorder == nil, "gone with its last owner, the popover open");
        CHECK(host.pill.delegate == nil, "and the pill's delegate reads nil");
        [host.pill closePopover];
        CHECK(!host.pill.popoverShown, "a close with no delegate is fine");

        [host.pill openPopover];
        popover = host.popover;
        weakPill = host.pill;
        host = PillHost();
    }
    g_context = "the popover keeps no pill";
    CHECK(weakPill == nil, "the pill goes with the panel's views, its popover still held and open");
    CHECK(popover.delegate == nil, "the popover's delegate reads nil");
    [popover close];
    CHECK(!popover.shown, "and closes with no one to tell");
}

#pragma mark - The list's input (D11)

NSEvent *wheelEvent(CGEventFlags flags) {
    CGEventRef cg = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitPixel, 1, -40);
    CGEventSetFlags(cg, flags);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    return event;
}

void testWheel() {
    g_context = "wheel";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    WheelRecordingView *view = (WheelRecordingView *)host.list.view;
    ListRecorder *list = (ListRecorder *)host.list.delegate;
    [host.pill scrollWheel:wheelEvent(0)];
    CHECK_EQ(view.wheels, 1, "a wheel over the pill reaches the list");
    CHECK_EQ(list.widthChanges, 0, "and scrolls, resizing nothing");
    [host.pill scrollWheel:wheelEvent(kCGEventFlagMaskControl)];
    CHECK_EQ(view.wheels, 2, "a Ctrl-wheel too");
    CHECK_EQ(list.widthChanges, 1, "which resizes the group column, as over the list");
}

void testDrags() {
    g_context = "drags";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10") stale:NO];
    ListRecorder *list = (ListRecorder *)host.list.delegate;
    NSPasteboard *pasteboard = [NSPasteboard pasteboardWithUniqueName];
    [pasteboard clearContents];
    [pasteboard setString:@"file:///tmp/status-pill-drop-test.flac" forType:NSPasteboardTypeFileURL];
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = pasteboard;
    info.location = centreInRoot(host);

    // Straight to the list at that point first: where the drop goes.
    [host.list.view draggingEntered:info];
    [host.list.view draggingUpdated:info];
    [host.list.view prepareForDragOperation:info];
    [host.list.view performDragOperation:info];
    [host.list.view concludeDragOperation:info];
    CHECK_EQ(list.drops.count, 1, "the list takes the drop");
    const NSInteger direct = list.drops.firstObject.integerValue;
    CHECK(direct > 0, "between rows near the bottom of the view");

    CHECK_EQ([host.pill draggingEntered:info], NSDragOperationCopy, "entering the pill: the list's copy");
    CHECK_EQ([host.pill draggingUpdated:info], NSDragOperationCopy, "moving over it");
    [host.pill draggingExited:info];
    [host.pill draggingEntered:info];
    [host.pill draggingUpdated:info];
    CHECK([host.pill prepareForDragOperation:info], "prepared");
    CHECK([host.pill performDragOperation:info], "dropped");
    [host.pill concludeDragOperation:info];
    CHECK_EQ(list.drops.count, 2, "the list took it");
    CHECK_EQ(list.drops.lastObject.integerValue, direct, "where it goes without the pill");
    [pasteboard releaseGlobally];
}

#pragma mark - Accessibility

void testAccessibility() {
    g_context = "accessibility";
    PillHost host = pillHost();
    [host.pill showLine:line("Probe 3/10", 3, 10, Icon::CircleLeftHalf) stale:NO];
    CHECK(host.pill.isAccessibilityElement, "an element");
    CHECK([host.pill.accessibilityRole isEqualToString:NSAccessibilityButtonRole], "a button");
    CHECK([host.pill.accessibilityLabel isEqualToString:@"Probe 3/10, Running"], "\"<text>, <state word>\"");
    [host.pill showLine:line("Scan failed", 0, 0, Icon::Cross, State::Failed) stale:YES];
    CHECK([host.pill.accessibilityLabel isEqualToString:@"Scan failed, Failed"], "the state's word");
    [host.pill showLine:line("", 0, 0, Icon::Check, State::Succeeded) stale:NO];
    CHECK([host.pill.accessibilityLabel isEqualToString:@"Done"], "the word alone with no text");

    CHECK(host.pill.accessibilityPerformPress, "a press opens the popover");
    CHECK(sameLog(host.recorder.log, @[@"will", @"present"]), ("as a click does: " + logText(host.recorder.log)).c_str());
    CHECK(host.pill.popoverShown, "open");
}

}  // namespace

int main() {
    @autoreleasepool {
        startAppKitWithNoWindow();
        testCreatedHidden();
        testShowPlaces();
        testFollowsTheClip();
        testNoRoom();
        testNoRoomClosesThePopover();
        testWidths();
        testFlippedRoot();
        testRedrawsOnChange();
        testDrawing();
        testStaleText();
        testGlyphColours();
        testNothingOutsideItsFrame();
        testHitTest();
        testClicks();
        testRealPopoverNeedsAWindow();
        testAncestorHide();
        testLeavingTheWindow();
        testNothingRetained();
        testWheel();
        testDrags();
        testAccessibility();
    }
    TEST_MAIN_END();
}
