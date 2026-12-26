//
//  ControlsViewsTests.mm
//  foo_jl_playback_controls_ext
//
//  The volume control and the Play button's circle, driven as a user and the
//  player drive them. What they show and report goes line by line against
//  Tests/fixtures/controls-views.txt, recorded on macOS 27.3.1 before their
//  logic moved to core/playback_controls, and again when the slider's range
//  became -60 to 0 dB.
//  JL_RECORD=1 writes the file anew.
//
// TEST_DEPS: src/UI/PlaybackPlayButton.mm src/UI/PlaybackControlsSlider.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "../src/UI/PlaybackControlsSlider.h"
#import "../src/UI/PlaybackPlayButton.h"
#import "../src/UI/VolumeSliderView.h"
#include "playback_controls/VolumeMemory.h"
#include "playback_controls/VolumeModel.h"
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

#pragma mark - Listener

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

// With Option the knob goes a quarter as far as the mouse, and doesn't jump to it.
static void checkFineDrag() {
    VolumeSliderView *view = [[VolumeSliderView alloc] initWithOrientation:VolumeSliderOrientationHorizontal memory:g_memory];
    VolumeListener *listener = [[VolumeListener alloc] init];
    view.delegate = listener;
    NSWindow *window = windowWith(view, NSMakeSize(224, 24));
    const size_t before = g_lines.size();
    PlaybackControlsSlider *slider = [view valueForKey:@"slider"];
    const double travel = NSWidth(slider.knobRange);
    CHECK(travel > 150 && travel < 200, "the knob's way");
    playerSays(view, -30);
    const auto press = [&](std::initializer_list<double> places) {
        const auto event = [&](NSEventType type, double x) {
            return [NSEvent mouseEventWithType:type location:NSMakePoint(x, 12) modifierFlags:NSEventModifierFlagOption timestamp:0
                                  windowNumber:window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
        };
        for (double x : places) [window postEvent:event(NSEventTypeLeftMouseDragged, x) atStart:NO];
        [window postEvent:event(NSEventTypeLeftMouseUp, *(places.end() - 1)) atStart:NO];
        [slider mouseDown:event(NSEventTypeLeftMouseDown, 50)];
    };
    press({50});
    CHECK_FLOAT_EQ(view.volumeDB, -30, "a press changes nothing");
    press({70, 90});
    CHECK_FLOAT_EQ(view.volumeDB, jl::playback_controls::VolumeModel::dbFromSlider(jl::playback_controls::VolumeModel::sliderFromDb(-30) + 100 * 40 / travel / 4), "a quarter of the way");
    CHECK_FLOAT_EQ(g_memory.audible(), view.volumeDB, "and the drag is over");
    press({-2000});
    CHECK_FLOAT_EQ(view.volumeDB, -100, "the end is silence");
    g_lines.resize(before);
}

static std::string frameText(NSRect r) {
    char text[96];
    snprintf(text, sizeof text, "%g,%g %gx%g", r.origin.x, r.origin.y, r.size.width, r.size.height);
    return text;
}

#pragma mark - Play button

static void recordPlayButton() {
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
        recordPlayButton();
        checkMuteBesideSteps();
        checkDragToSilence();
        checkFineDrag();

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
