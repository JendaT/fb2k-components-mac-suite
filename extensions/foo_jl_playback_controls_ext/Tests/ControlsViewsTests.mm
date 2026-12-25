//
//  ControlsViewsTests.mm
//  foo_jl_playback_controls_ext
//
//  The volume control, the classic and the stacked view and the Play button,
//  driven as a user and the player drive them. What they show and report goes
//  line by line against Tests/fixtures/controls-views.txt, recorded on macOS
//  27.3.1 before their logic moved to core/playback_controls.
//  JL_RECORD=1 writes the file anew.
//
// TEST_DEPS: src/UI/PlaybackControlsView.mm src/UI/PlaybackControlsStackedView.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "../src/UI/PlaybackControlsStackedView.h"
#import "../src/UI/PlaybackControlsView.h"
#import "../src/UI/PlaybackPlayButton.h"
#import "../src/UI/VolumeSliderView.h"
#include "playback_controls/VolumeMemory.h"
#include "TestHarness.h"

#include <cmath>
#include <cstdarg>
#include <cstdlib>
#include <fstream>
#include <vector>

static std::vector<std::string> g_lines;
static jl::playback_controls::VolumeMemory g_memory{jl::makeMemorySettings()};

__attribute__((format(printf, 1, 2))) static void say(const char *format, ...) {
    char line[512];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(line, sizeof line, format, arguments);
    va_end(arguments);
    g_lines.push_back(line);
}

static const char *symbolOf(NSImage *image) {
    static NSArray<NSString *> *names = @[
        @"speaker.slash.fill", @"speaker.fill", @"speaker.wave.1.fill", @"speaker.wave.2.fill",
        @"speaker.wave.3.fill", @"play.fill", @"pause.fill"
    ];
    for (NSString *name in names) {
        NSImage *known = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
        if ([known.TIFFRepresentation isEqual:image.TIFFRepresentation]) return name.UTF8String;
    }
    return "?";
}

static std::string listOf(NSArray<NSNumber *> *numbers) {
    std::string text;
    for (id number in numbers) text += (text.empty() ? "" : ",") + std::string([number description].UTF8String);
    return "[" + text + "]";
}

#pragma mark - Listeners

@interface VolumeListener : NSObject <VolumeSliderViewDelegate>
@property (nonatomic, copy) void (^onChange)(void);  // once, at the next one
@end
@implementation VolumeListener
- (void)volumeSliderView:(VolumeSliderView *)view didChangeVolume:(float)volumeDB {
    say("  sends %.9g dB", volumeDB);
    g_memory.heard(volumeDB);  // the player reports it
    void (^onChange)(void) = self.onChange;
    self.onChange = nil;
    if (onChange) onChange();
}
- (void)volumeSliderView:(VolumeSliderView *)view didStepVolume:(int)direction {
    say("  sends step %d", direction);
}
- (void)volumeSliderViewDidToggleDeviceMute:(VolumeSliderView *)view {
    say("  sends device mute");
}
@end

@interface ControlsListener : NSObject <PlaybackControlsViewDelegate>
@property (nonatomic) int orderChanges;
@end
@implementation ControlsListener
- (void)controlsViewDidTapPlayPause:(NSView *)view { say("  tap play"); }
- (void)controlsViewDidTapStop:(NSView *)view { say("  tap stop"); }
- (void)controlsViewDidTapPrevious:(NSView *)view { say("  tap previous"); }
- (void)controlsViewDidTapNext:(NSView *)view { say("  tap next"); }
- (void)controlsView:(NSView *)view didChangeVolume:(float)volume { say("  volume %.9g dB", volume); }
- (void)controlsView:(NSView *)view didStepVolume:(int)direction { say("  volume step %d", direction); }
- (void)controlsViewDidChangeButtonOrder:(NSView *)view { self.orderChanges++; }
@end

// Only the two members that the view reads.
@interface FakeDrag : NSObject
@property (nonatomic) NSPoint draggingLocation;
@property (nonatomic, strong) NSPasteboard *draggingPasteboard;
@end
@implementation FakeDrag
@end

// Starts no real drag, which would follow the user's mouse.
@interface TestControlsView : PlaybackControlsView
@property (nonatomic) NSInteger startedWith;
@property (nonatomic) NSRect startedFrom;
@end
@implementation TestControlsView
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items
                                               event:(NSEvent *)event
                                              source:(id<NSDraggingSource>)source {
    NSPasteboardItem *item = (NSPasteboardItem *)items.firstObject.item;
    NSData *data = [item dataForType:@"com.foobar2000.playbackcontrols.button"];
    self.startedWith = [[NSKeyedUnarchiver unarchivedObjectOfClass:NSNumber.class fromData:data error:nil] integerValue];
    self.startedFrom = items.firstObject.draggingFrame;
    return nil;
}
@end

#pragma mark - Volume

static void sayVolume(VolumeSliderView *view) {
    NSSlider *slider = [view valueForKey:@"slider"];
    NSButton *mute = [view valueForKey:@"muteButton"];
    NSTextField *value = [view valueForKey:@"stepValueLabel"];
    NSButton *down = [view valueForKey:@"stepDownButton"], *up = [view valueForKey:@"stepUpButton"];
    NSString *tip = slider.toolTip;
    CHECK([slider.accessibilityValueDescription isEqual:tip], "the volume is read out");
    CHECK([mute.toolTip isEqual:view.volumeDB <= -100 && !view.stepped ? @"Unmute" : @"Mute"], "the mute button's tooltip");
    CHECK([mute.accessibilityLabel isEqual:mute.toolTip], "the mute button is read out");
    if (view.stepped) {
        say("  steps '%s' down %d up %d, hidden %d%d%d%d%d", value.stringValue.UTF8String, down.enabled, up.enabled,
            slider.hidden, mute.hidden, value.hidden, down.hidden, up.hidden);
    } else {
        say("  %.9g dB, slider %.9g, %s, tip %s, hidden %d%d%d%d%d", view.volumeDB, slider.doubleValue,
            symbolOf(mute.image), tip.UTF8String, slider.hidden, mute.hidden, value.hidden, down.hidden, up.hidden);
    }
}

static void press(VolumeSliderView *view, NSString *key) {
    NSButton *button = [view valueForKey:key];
    say("press %s", key.UTF8String);
    [NSApp sendAction:button.action to:button.target from:button];
    sayVolume(view);
}

static void drag(VolumeSliderView *view, double to) {
    NSSlider *slider = [view valueForKey:@"slider"];
    say("drag to %.9g", to);
    slider.doubleValue = to;
    [NSApp sendAction:slider.action to:slider.target from:slider];
    sayVolume(view);
}

static void playerSays(VolumeSliderView *view, float db) {
    g_memory.heard(db);
    [view setVolumeDB:db];
}

static void recordVolume() {
    VolumeListener *listener = [[VolumeListener alloc] init];
    VolumeSliderView *view = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:g_memory];
    view.delegate = listener;
    say("volume: new");
    sayVolume(view);
    for (float db : {-120.f, -100.f, -99.99f, -75.55f, -50.01f, -50.f, -49.99f, -20.01f, -20.f, -19.99f, -5.01f, -5.f,
                     -4.99f, -0.92f, -0.05f, -0.04f, 0.f, 3.f}) {
        say("player %.9g dB", db);
        playerSays(view, db);
        sayVolume(view);
    }
    for (double to : {0., 0.001, 0.4, 25.3, 50., 79.95, 95.05, 99.999, 100.}) drag(view, to);

    say("mute and back");
    playerSays(view, -12.5f);
    press(view, @"muteButton");
    press(view, @"muteButton");
    say("mute, then the player says otherwise");
    press(view, @"muteButton");
    playerSays(view, -30.f);
    sayVolume(view);
    press(view, @"muteButton");
    press(view, @"muteButton");
    say("mute, then drag");
    press(view, @"muteButton");
    drag(view, 60);
    press(view, @"muteButton");
    press(view, @"muteButton");
    say("dragged to the bottom, then unmuted");
    drag(view, 0);
    press(view, @"muteButton");

    view = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:g_memory];
    view.delegate = listener;
    say("new, silent from the start, then unmuted");
    g_memory = jl::playback_controls::VolumeMemory{jl::makeMemorySettings()};
    playerSays(view, -100.f);
    press(view, @"muteButton");

    say("steps");
    [view setStepVolume:40 canStepDown:YES canStepUp:YES deviceMuted:nil];
    sayVolume(view);
    press(view, @"stepDownButton");
    press(view, @"stepUpButton");
    [view setStepVolume:-80 canStepDown:NO canStepUp:YES deviceMuted:nil];
    sayVolume(view);
    [view setStepVolume:100 canStepDown:YES canStepUp:NO deviceMuted:nil];
    sayVolume(view);
    [view setVolumeDB:-7.f];
    sayVolume(view);
}

// Where the parts of the steps stand, by the width.
static void checkMuteBesideSteps() {
    VolumeSliderView *view = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:g_memory];
    VolumeListener *listener = [[VolumeListener alloc] init];
    view.delegate = listener;
    NSButton *mute = [view valueForKey:@"muteButton"], *down = [view valueForKey:@"stepDownButton"];
    const auto at = [&](double width) {
        [view setFrameSize:NSMakeSize(width, 24)];
        [view layoutSubtreeIfNeeded];
        return NSMinX([down alignmentRectForFrame:down.frame]);
    };
    [view setStepVolume:40 canStepDown:YES canStepUp:YES deviceMuted:@NO];
    CHECK_FLOAT_EQ(at(84), 24, "the steps after the mute button");
    CHECK(!mute.hidden && [mute.toolTip isEqual:@"Mute"], "mute at 84");
    CHECK_FLOAT_EQ(at(83), 0, "the steps alone");
    CHECK(mute.hidden, "no mute at 83");
    CHECK_FLOAT_EQ(at(100), 24, "the steps after the mute button again");
    [view setStepVolume:40 canStepDown:YES canStepUp:YES deviceMuted:@YES];
    CHECK(!strcmp(symbolOf(mute.image), "speaker.slash.fill") && [mute.toolTip isEqual:@"Unmute"], "a muted device");
    const size_t before = g_lines.size();
    [NSApp sendAction:mute.action to:mute.target from:mute];
    CHECK(g_lines.size() == before + 1 && g_lines.back() == "  sends device mute", "only the device is muted");
    g_lines.resize(before);
    [view setStepVolume:40 canStepDown:YES canStepUp:YES deviceMuted:nil];
    CHECK_FLOAT_EQ(at(100), 0, "a device that can't tell has the steps alone");
    CHECK(mute.hidden, "and no mute button");
}

static NSWindow *windowWith(NSView *view, NSSize size) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:YES];
    window.releasedWhenClosed = NO;
    view.frame = NSMakeRect(0, 0, size.width, size.height);
    [window.contentView addSubview:view];
    [window.contentView layoutSubtreeIfNeeded];
    return window;
}

static NSEvent *mouse(NSEventType type, NSPoint at, NSWindow *window) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}

// The player reports the way down, and yet unmuting goes back to the volume before the drag. AppKit follows the real
// mouse, whose button isn't down, so the way down is told from inside the press.
static void checkDragToSilence() {
    VolumeSliderView *view = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:g_memory];
    VolumeListener *listener = [[VolumeListener alloc] init];
    view.delegate = listener;
    NSWindow *window = windowWith(view, NSMakeSize(124, 24));
    const size_t before = g_lines.size();
    NSSlider *slider = [view valueForKey:@"slider"];
    playerSays(view, -40);
    __block BOOL moved = NO;
    listener.onChange = ^{
        moved = YES;
        for (double to : {30., 5., 0.}) {
            slider.doubleValue = to;
            [NSApp sendAction:slider.action to:slider.target from:slider];
        }
    };
    const NSPoint knob = [slider convertPoint:NSMakePoint(NSWidth(slider.bounds) * 0.6, NSMidY(slider.bounds)) toView:nil];
    [slider mouseDown:mouse(NSEventTypeLeftMouseDown, knob, window)];
    CHECK(moved, "the press is a change");
    CHECK_FLOAT_EQ(view.volumeDB, -100, "dragged to silence");
    NSButton *mute = [view valueForKey:@"muteButton"];
    [NSApp sendAction:mute.action to:mute.target from:mute];
    CHECK_FLOAT_EQ(view.volumeDB, -40, "unmuted to the volume before the drag");
    playerSays(view, -30);
    CHECK_FLOAT_EQ(g_memory.audible(), -30, "the memory hears again");
    g_lines.resize(before);
}

#pragma mark - Classic view

static NSArray<NSView *> *arranged(PlaybackControlsView *view) {
    return ((NSStackView *)[view valueForKey:@"stackView"]).arrangedSubviews;
}

static std::string shown(PlaybackControlsView *view) {
    NSArray *all = [view valueForKey:@"buttonViews"];
    NSMutableArray *indexes = [NSMutableArray array];
    for (NSView *item in arranged(view)) [indexes addObject:@([all indexOfObject:item])];
    return listOf(indexes);
}

static std::string frameText(NSRect r) {
    char text[96];
    snprintf(text, sizeof text, "%g,%g %gx%g", r.origin.x, r.origin.y, r.size.width, r.size.height);
    return text;
}

using jl::playback_controls::ButtonOrder;

static std::shared_ptr<ButtonOrder> orderOf(BOOL compact, NSArray *numbers) {
    auto order = std::make_shared<ButtonOrder>(compact);
    if (numbers) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:numbers options:0 error:nil];
        CHECK(order->read({(const char *)json.bytes, json.length}), "the order is read");
    }
    return order;
}

static NSArray *kept(const std::shared_ptr<ButtonOrder> &order) {
    const std::string json = order->json();
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json.data() length:json.size()] options:0 error:nil];
}

static TestControlsView *classic(const std::shared_ptr<ButtonOrder> &order, ControlsListener *listener, NSWindow **window) {
    TestControlsView *view = [[TestControlsView alloc] initWithOrder:order memory:g_memory];
    view.delegate = listener;
    const BOOL compact = order->compact();
    *window = windowWith(view, compact ? NSMakeSize(172, 32) : NSMakeSize(400, 50));
    return view;
}

static void endDrag(PlaybackControlsView *view) {
    NSDraggingSession *none = nil;
    [view draggingSession:none endedAtPoint:NSZeroPoint operation:NSDragOperationNone];
}

// A symbol's frame around its 28 points depends on the macOS version, so the items get plain frames for what follows.
static void placePlainly(PlaybackControlsView *view) {
    double x = 0;
    for (NSView *item in arranged(view)) {
        const NSSize size = [item alignmentRectForFrame:item.frame].size;
        item.frame = NSMakeRect(x, 6, size.width, 28);
        x += size.width + 4;
    }
}

static const int kScale = 4;  // pixels to the point

// What drawRect: draws, as RGBA from the top row down.
static std::vector<unsigned char> drawn(PlaybackControlsView *view) {
    const int w = (int)NSWidth(view.bounds) * kScale, h = (int)NSHeight(view.bounds) * kScale;
    std::vector<unsigned char> pixels((size_t)w * h * 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels.data(), w, h, 8, w * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGContextScaleCTM(context, kScale, kScale);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
    [view drawRect:view.bounds];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(context);
    return pixels;
}

// Where the drop line goes: the box of the pixels that are set.
static std::string indicatorOf(PlaybackControlsView *view) {
    const int scale = kScale, w = (int)NSWidth(view.bounds) * scale, h = (int)NSHeight(view.bounds) * scale;
    const std::vector<unsigned char> pixels = drawn(view);
    int left = w, right = -1, low = h, high = -1;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            if (pixels[((size_t)(h - 1 - y) * w + x) * 4 + 3] == 0) continue;
            left = MIN(left, x); right = MAX(right, x + 1); low = MIN(low, y); high = MAX(high, y + 1);
        }
    }
    if (right < 0) return "none";
    return frameText(NSMakeRect((double)left / scale, (double)low / scale, (double)(right - left) / scale,
                                (double)(high - low) / scale));
}

static void recordClassic() {
    ControlsListener *listener = [[ControlsListener alloc] init];
    NSWindow *window = nil;

    say("classic: order, what is shown, what is kept");
    NSArray *orders = @[
        @[ @0, @1, @2, @3, @4, @5 ], @[ @5, @4, @3, @2, @1, @0 ], @[ @2, @0 ], @[], @[ @0, @1, @0, @2, @1 ],
        @[ @-1, @6, @99, @3 ], @[ @1.7, @"2", @YES, @4 ], @[ @1, @5 ]
    ];
    for (NSArray *order in orders) {
        for (BOOL compact : {NO, YES}) {
            const auto saved = orderOf(compact, order);
            TestControlsView *view = classic(saved, listener, &window);
            say("%s %s: shows %s, keeps %s", compact ? "compact" : "full", listOf(order).c_str(), shown(view).c_str(),
                listOf(kept(saved)).c_str());
        }
    }

    for (BOOL compact : {NO, YES}) {
        TestControlsView *view = classic(orderOf(compact, nil), listener, &window);
        say("%s: size when new, then where the row puts its items", compact ? "compact" : "full");
        TestControlsView *fresh = [[TestControlsView alloc] initWithOrder:orderOf(compact, nil) memory:g_memory];
        say("  %s", frameText(fresh.frame).c_str());
        for (NSView *item in arranged(view)) say("  %s", frameText([item alignmentRectForFrame:item.frame]).c_str());
        placePlainly(view);

        FakeDrag *info = [[FakeDrag alloc] init];
        say("not editing: update %lu, drop %d", (unsigned long)[view draggingUpdated:(id)info],
            [view performDragOperation:(id)info]);
        [view enterEditingMode];
        say("drop place and line by x");
        long last = -2;
        for (double x = 0; x <= NSWidth(view.bounds); x += 0.5) {
            info.draggingLocation = NSMakePoint(x, 10);
            [view draggingUpdated:(id)info];
            const long target = [[view valueForKey:@"dropTargetIndex"] integerValue];
            if (target == last) continue;
            say("  from %g: %ld, line %s", x, target, indicatorOf(view).c_str());
            last = target;
        }
        [view draggingExited:(id)info];
        say("  left: %ld, line %s", (long)[[view valueForKey:@"dropTargetIndex"] integerValue], indicatorOf(view).c_str());

        say("press and drag by x");
        long pressed = -2;
        for (double x = 0; x <= NSWidth(view.bounds); x += 0.5) {
            endDrag(view);
            [view mouseDown:mouse(NSEventTypeLeftMouseDown, NSMakePoint(x, 12), window)];
            NSView *item = [view valueForKey:@"draggedView"];
            const long index = item ? (long)[arranged(view) indexOfObject:item] : -1;
            if (index == pressed) continue;
            say("  from %g: %ld", x, index);
            pressed = index;
        }
        for (double y = 0; y <= NSHeight(view.bounds); y += 1) {
            endDrag(view);
            [view mouseDown:mouse(NSEventTypeLeftMouseDown, NSMakePoint(10, y), window)];
            if ([view valueForKey:@"draggedView"]) { say("  lowest y that counts: %g", y); break; }
        }

        say("how far a press has to move, from the first item's centre");
        NSView *first = arranged(view).firstObject;
        for (double by : {0., 3., 5., 5.01, 9.}) {
            placePlainly(view);
            const NSPoint centre = NSMakePoint(NSMidX(first.frame), NSMidY(first.frame));
            endDrag(view);
            [view mouseDown:mouse(NSEventTypeLeftMouseDown, centre, window)];
            view.startedWith = -1;
            [view mouseDragged:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(centre.x + by, centre.y), window)];
            say("  %g: %ld, alpha %g", by, (long)view.startedWith, first.alphaValue);
            if (view.startedWith >= 0) say("  image at the item's frame: %d", NSEqualRects(view.startedFrom, first.frame));
        }
        endDrag(view);
        [view exitEditingMode];
    }

    say("drops: from, to, what is left as the order");
    for (BOOL compact : {NO, YES}) {
        const long count = compact ? 4 : 6;
        for (long from = -1; from <= count; from++) {
            for (long to = -1; to <= count + 1; to++) {
                const auto order = orderOf(compact, nil);
                TestControlsView *view = classic(order, listener, &window);
                [view enterEditingMode];
                [view setValue:@(to) forKey:@"dropTargetIndex"];
                FakeDrag *info = [[FakeDrag alloc] init];
                info.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
                [info.draggingPasteboard setData:[NSKeyedArchiver archivedDataWithRootObject:@(from)
                                                                       requiringSecureCoding:NO
                                                                                       error:nil]
                                         forType:@"com.foobar2000.playbackcontrols.button"];
                listener.orderChanges = 0;
                const BOOL taken = [view performDragOperation:(id)info];
                say("  %s %ld to %ld: %d, told %d, shows %s, keeps %s, place %ld", compact ? "compact" : "full", from, to,
                    taken, listener.orderChanges, shown(view).c_str(), listOf(kept(order)).c_str(),
                    (long)[[view valueForKey:@"dropTargetIndex"] integerValue]);
                [info.draggingPasteboard releaseGlobally];
            }
        }
    }
    say("a drop puts an order as read in shape");
    const auto order = orderOf(NO, @[ @1.7, @9, @0, @0, @3 ]);
    TestControlsView *untidy = classic(order, listener, &window);
    [untidy enterEditingMode];
    [untidy exitEditingMode];
    say("  no drop: %s", listOf(kept(order)).c_str());
    [untidy enterEditingMode];
    [untidy setValue:@0 forKey:@"dropTargetIndex"];
    FakeDrag *info = [[FakeDrag alloc] init];
    info.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [info.draggingPasteboard setData:[NSKeyedArchiver archivedDataWithRootObject:@2 requiringSecureCoding:NO error:nil]
                             forType:@"com.foobar2000.playbackcontrols.button"];
    [untidy performDragOperation:(id)info];
    [info.draggingPasteboard releaseGlobally];
    say("  dropped: %s", listOf(kept(order)).c_str());

    say("taps and states");
    TestControlsView *view = classic(orderOf(NO, nil), listener, &window);
    for (NSString *key in @[ @"previousButton", @"stopButton", @"playPauseButton", @"nextButton" ]) {
        NSButton *button = [view valueForKey:key];
        [NSApp sendAction:button.action to:button.target from:button];
    }
    for (int state = 0; state < 4; state++) {
        [view updatePlayPauseState:state & 1 isPaused:(state & 2) != 0];
        say("  playing %d paused %d: %s", state & 1, state >> 1,
            symbolOf([(NSButton *)[view valueForKey:@"playPauseButton"] image]));
    }
    drag([view valueForKey:@"volumeSlider"], 42);
    [view updateStepVolume:12 canStepDown:YES canStepUp:NO deviceMuted:nil];
    press([view valueForKey:@"volumeSlider"], @"stepDownButton");
}

// Numbers that the recorded lines don't show.
static void checkEditModeNumbers() {
    NSWindow *window = nil;
    TestControlsView *view = classic(orderOf(NO, nil), nil, &window);
    NSPressGestureRecognizer *longPress = [view valueForKey:@"longPressRecognizer"];
    CHECK_FLOAT_EQ(longPress.minimumPressDuration, 0.5, "seconds of the long press");

    [view enterEditingMode];
    for (NSView *item in arranged(view)) {
        CABasicAnimation *jiggle = (CABasicAnimation *)[item.layer animationForKey:@"jiggle"];
        CHECK_FLOAT_EQ([jiggle.fromValue doubleValue], -0.03, "jiggle starts at");
        CHECK_FLOAT_EQ([jiggle.toValue doubleValue], 0.03, "jiggle ends at");
        CHECK_FLOAT_EQ(jiggle.duration, 0.1, "seconds of a jiggle");
    }

    // Round ends of radius r take (4 - pi) r^2 from the line's 3 by 42 points; antialiasing is 0.1 off.
    [view setValue:@0 forKey:@"dropTargetIndex"];
    placePlainly(view);
    arranged(view).firstObject.frame = NSMakeRect(20, 6, 28, 28);
    const std::vector<unsigned char> pixels = drawn(view);
    double area = 0;
    for (size_t i = 3; i < pixels.size(); i += 4) area += pixels[i] / 255.0 / (kScale * kScale);
    CHECK(std::fabs(area - (3 * 42 - (4 - M_PI) * 1.5 * 1.5)) < 0.3, "radius of the drop line's ends");
    [view exitEditingMode];
}

#pragma mark - Stacked view and its Play button

static void recordStacked() {
    say("stacked");
    PlaybackControlsStackedView *view = [[PlaybackControlsStackedView alloc] initWithMemory:g_memory];
    PlaybackPlayButton *play = [view valueForKey:@"playPauseButton"];
    NSView *info = [view valueForKey:@"trackInfoView"];
    for (int state = 0; state < 4; state++) {
        [view updatePlayPauseState:state & 1 isPaused:(state & 2) != 0];
        say("  playing %d paused %d: pause %d, '%s', dimmed %d", state & 1, state >> 1, play.showsPause,
            play.accessibilityLabel.UTF8String, [[info valueForKey:@"topRowColor"] isEqual:NSColor.secondaryLabelColor]);
    }
    say("play button: the circle by the button's size");
    for (NSSize size : {NSMakeSize(32, 32), NSMakeSize(40, 32), NSMakeSize(20, 32), NSMakeSize(33, 25), NSMakeSize(0, 0)}) {
        PlaybackPlayButton *button = [[PlaybackPlayButton alloc] initWithDiameter:32 target:nil action:nil];
        button.frame = NSMakeRect(5, 6, size.width, size.height);
        say("  %gx%g: %s", size.width, size.height, frameText(button.focusRingMaskBounds).c_str());
    }
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        recordVolume();
        recordClassic();
        recordStacked();
        checkEditModeNumbers();
        checkMuteBesideSteps();
        checkDragToSilence();

        std::string path = __FILE__;
        path = path.substr(0, path.rfind('/')) + "/fixtures/controls-views.txt";
        if (getenv("JL_RECORD")) {
            std::ofstream out(path);
            for (const std::string &line : g_lines) out << line << '\n';
            printf("recorded %zu lines\n", g_lines.size());
        }
        std::ifstream in(path);
        std::vector<std::string> expected;
        for (std::string line; std::getline(in, line);) expected.push_back(line);
        CHECK_EQ(g_lines.size(), expected.size(), "as many lines as recorded");
        for (size_t i = 0; i < g_lines.size() && i < expected.size(); i++) {
            g_checks++;
            if (g_lines[i] == expected[i]) continue;
            g_failures++;
            printf("FAIL controls-views.txt:%zu: got '%s', expected '%s'\n", i + 1, g_lines[i].c_str(), expected[i].c_str());
        }
    }
    TEST_MAIN_END();
}
