//
//  ViewInputTests.mm
//  foo_wave_seekbar_mac
//
//  The real view under the mouse, line by line against what was recorded in
//  Tests/fixtures/reference/input.txt: where a click seeks to at every size
//  and with every scale, the bottom bar segment by segment with its menus,
//  the loop dragged, zoom, pan and the follow modes, what accessibility says,
//  and the console's lines about phrase markers.
//
//  WAVESEEK_RECORD=1 build/tests/ViewInputTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: src/Core/WaveformData.cpp src/Core/ColumnAggregator.cpp src/Core/ThemeTokens.cpp src/Core/TrackAnalyzer.cpp src/UI/CursorEffectPainter.mm ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -framework Accelerate -framework ImageIO -lz
//

#include "ReferenceLines.h"
#include "ReferenceView.h"

#import <objc/runtime.h>

#include <cstdarg>

namespace config = waveform_config;

static std::string g_log;
static NSEventModifierFlags g_flags = 0;    // the keys held
static NSInteger g_choose = -1;             // the item picked from the next menu; -1: none

static void note(const char *format, ...) {
    char text[400];
    va_list args;
    va_start(args, format);
    std::vsnprintf(text, sizeof text, format, args);
    va_end(args);
    g_log += std::string(text) + "\n";
}

@interface InputDelegate : NSObject <WaveformSeekbarViewDelegate>
@end
@implementation InputDelegate
- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time { note("  seek %.6f", time); }
- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view { return view.playbackPosition * view.trackDuration; }
- (void)waveformSeekbarViewRequestsContextMenu:(WaveformSeekbarView *)view atPoint:(NSPoint)point {
    note("  context menu at %g %g", point.x, point.y);
}
@end

namespace {

constexpr double kDuration = 120.0;

InputDelegate *g_delegate;

void store(const char *key, int64_t value) { config::settingsStore().setInt(key, value); }

// Notes what the settings became since the last call
void noteSettings() {
    static std::map<std::string, int64_t> known;
    for (const auto &[key, value] : fakehost::store.values) {
        const auto it = known.find(key);
        if (it == known.end() || it->second != value) note("  %s = %lld", key.c_str(), (long long)value);
    }
    known = fakehost::store.values;
}
void takeSettings() {
    const std::string kept = g_log;
    noteSettings();
    g_log = kept;
}

void noteConsole() {
    for (const std::string &l : fakehost::consoleLines.lines) note("  console: %s", l.c_str());
    fakehost::consoleLines.lines.clear();
}

void draw(ReferenceView *view) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)view.bounds.size.width, (size_t)view.bounds.size.height, 8, 0, space,
                                             (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    [view.appearance performAsCurrentDrawingAppearance:^{ [view drawRect:view.bounds]; }];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    noteConsole();
}

waveseek::PhraseGrid steadyGrid() {
    waveseek::PhraseGrid g;
    g.summary.bpm = 120.0;
    g.summary.anchor_seconds = 0.25;
    g.summary.tempo_strength = 0.9f;
    g.summary.phrase_confidence = 0.8f;
    g.bars.assign(59, jl_bar_stat{ 0, 4, 64, 0 });
    return g;
}

struct Subject {
    WaveformData data;
    waveseek::PhraseGrid grid = steadyGrid();
    ReferenceView *view = nil;

    ReferenceView *make(CGFloat width, CGFloat height, CGFloat scale = 1) {
        g_now = 1000.0;
        view = [[ReferenceView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
        view.screenScale = scale;
        view.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        view.delegate = g_delegate;
        view.waveformData = &data;
        view.trackDuration = kDuration;
        view.playing = YES;
        view.playbackPosition = 0.4;
        view.phraseGrid = &grid;
        noteConsole();
        takeSettings();
        return view;
    }
    void press(double x, double y) {
        [view mouseMoved:at(x, y)];
        [view mouseDown:at(x, y)];
        noteSettings();
    }
    void click(double x, double y) {
        press(x, y);
        [view mouseUp:at(x, y)];
    }
    void drag(double x, double y) { [view mouseDragged:at(x, y)]; }
    static NSEvent *at(double x, double y) {
        FakeEvent *e = (FakeEvent *)eventAt(x, y);
        e.modifierFlags = g_flags;
        return (NSEvent *)e;
    }
    void pinch(double x, double by) {
        FakeEvent *e = (FakeEvent *)at(x, view.bounds.size.height / 2);
        e.magnification = by;
        [view magnifyWithEvent:(NSEvent *)e];
        note("  zoom %.9g", view.zoomFactor);
    }
    void wheel(double x, double dx, double dy, bool precise = false, bool inverted = false, bool momentum = false) {
        FakeEvent *e = (FakeEvent *)at(x, view.bounds.size.height / 2);
        e.scrollingDeltaX = dx;
        e.scrollingDeltaY = dy;
        e.hasPreciseScrollingDeltas = precise;
        e.isDirectionInvertedFromDevice = inverted;
        e.momentumPhase = momentum ? NSEventPhaseChanged : NSEventPhaseNone;
        [view scrollWheel:(NSEvent *)e];
        note("  zoom %.9g", view.zoomFactor);
    }
};

void reset() {
    fakehost::store.values.clear();
    g_flags = 0;
    g_choose = -1;
}

// The scales take their room only where enough is left
void testClicks(Subject &s) {
    for (const int slot : { 0, 1, 2 }) {
        for (const int size : { 10, 16 }) {
            for (const auto &[width, height] : { std::pair{ 700.5, 130.0 }, { 270.0, 61.0 }, { 230.0, 44.0 } }) {
                reset();
                store(config::kKeyTimeRuler, 1);
                store(config::kKeyTextSize, size);
                s.make(width, height, slot == 1 ? 2 : 1);
                if (slot) [s.view setHostPresentation:waveseek::presentationFor(slot == 1 ? jl::HostSlot::Bar : jl::HostSlot::Top)];
                note("# clicks at %gx%g, text %d, host %d", width, height, size, slot);
                for (double x : { -5.0, 0.0, 33.3, width / 2, width - 60, width - 50, width - 1, width + 5 }) {
                    note(" at %g", x);
                    s.click(x, height - 1);
                }
            }
        }
    }
    reset();
    note("# without a track");
    s.make(300, 80);
    s.view.trackDuration = 0;
    s.click(100, 70);
    note("  %s", [(NSString *)[s.view accessibilityValue] UTF8String]);
    note("  steps %d %d", [s.view accessibilityPerformIncrement], [s.view accessibilityPerformDecrement]);
    s.view.trackDuration = kDuration;
    for (double p : { 0.01, 0.5, 0.99 }) {
        s.view.playbackPosition = p;
        note("  %s", [(NSString *)[s.view accessibilityValue] UTF8String]);
        note("  steps %d %d", [s.view accessibilityPerformIncrement], [s.view accessibilityPerformDecrement]);
    }
    [s.view rightMouseDown:Subject::at(12, 34)];
}

// Every fourth point of the bar's row, left to right
void testBar(Subject &s) {
    for (const int mode : { config::ControlsNone, config::ControlsMixer }) {
        for (const double width : { 460.0, 340.0, 150.0, 40.0 }) {
            for (const bool grid : { true, false }) {
                if (mode == config::ControlsNone && (width != 340.0 || !grid)) continue;
                note("# the bar at %g, controls %d, %s", width, mode, grid ? "grid" : "no grid");
                for (double x = std::max(0.0, width - 330.0); x < width; x += 4) {
                    reset();
                    store(config::kKeyControlsMode, mode);
                    store(config::kKeyLevelScale, 0);
                    store(config::kKeySnapToBeat, 0);
                    s.make(width, 70);
                    if (!grid) s.view.phraseGrid = nullptr;
                    note(" at %g", x);
                    s.click(x, 14);
                }
            }
        }
    }
    // What the menus' items store, and the marks they show then
    for (const bool sizes : { false, true }) {
        for (NSInteger item = 0; item < 6; ++item) {
            reset();
            store(config::kKeyControlsMode, config::ControlsMixer);
            store(config::kKeyLevelScale, 0);
            s.make(460, 70);
            note("# item %ld of the %s menu", (long)item, sizes ? "size" : "cog's");
            g_choose = item;
            // The size menu shows its number, in a different place for each text size
            for (double x = sizes ? 200 : 440; x < 455; x += 4) {
                const size_t before = g_log.size();
                [s.view mouseMoved:Subject::at(x, 14)];
                [s.view mouseDown:Subject::at(x, 14)];
                noteSettings();
                if (g_log.find("popup", before) != std::string::npos) break;
            }
            g_choose = -1;
            [s.view reloadSettings];
            s.click(441, 14);
        }
    }
}

void testLoopDrag(Subject &s) {
    note("# Option-drags of the loop");
    reset();
    store(config::kKeyControlsMode, config::ControlsMixer);
    store(config::kKeyBeatSize, 16);
    store(config::kKeyLevelScale, 0);
    s.make(600, 80);
    g_flags = NSEventModifierFlagOption;
    s.click(250, 70);       // no loop yet: a seek
    g_flags = 0;
    double loopButton = 0;
    for (double x = 520; x < 580; x += 2) {     // Loop is left of the cog
        const size_t before = g_log.size();
        s.click(x, 14);
        if (s.view.mixer.loop().active()) { loopButton = x; break; }
        (void)before;
    }
    note(" loop on by the button at %g", loopButton);
    g_flags = NSEventModifierFlagOption;
    s.press(245, 70);
    for (double x : { 260.0, 300.0, 599.0, 180.0 }) s.drag(x, 70);
    [s.view mouseUp:Subject::at(180, 70)];
    note(" loop %.6f-%.6f", s.view.mixer.loop().start, s.view.mixer.loop().end);
    g_flags = 0;
    note(" with Snap, a drag");
    s.press(100, 70);
    for (double x : { 101.0, 104.0, 111.0 }) s.drag(x, 70);
    [s.view mouseUp:Subject::at(111, 70)];
}

void testZoom(Subject &s) {
    for (const int follow : { config::FollowNone, config::FollowCursor, config::FollowCentre }) {
        note("# zoom, follow %d", follow);
        reset();
        store(config::kKeyZoomFollow, follow);
        store(config::kKeyControlsMode, config::ControlsAnalytics);
        s.make(500, 100);
        const auto ends = [&] {
            for (double x : { 0.0, 200.0, 440.0 }) s.click(x, 95);
        };
        s.wheel(100, 0, 3);
        ends();
        s.wheel(300, 0, 50, true);
        s.wheel(300, 0, 50, true, true);
        s.wheel(300, 0, 50, true, false, true);     // momentum
        s.wheel(300, 7, 2);                         // sideways: pan
        ends();
        s.wheel(300, -300, 2, true);
        ends();
        s.pinch(250, 1.5);
        ends();
        note(" playing on");
        for (double p : { 0.41, 0.42, 0.6, 0.62, 0.99, 0.0 }) {
            g_now += 0.5;
            s.view.playbackPosition = p;
            ends();
        }
        s.pinch(250, 9);
        s.pinch(250, -0.3);
        note(" Reset zoom");
        for (double x = 300; x < 440 && s.view.zoomFactor > 1; x += 8) s.click(x, 20);
        note("  zoom %.9g", s.view.zoomFactor);
        s.wheel(300, 5, 0);
        s.pinch(250, 1);
        s.view.waveformData = nullptr;
        note("  zoom %.9g", s.view.zoomFactor);
        s.pinch(250, 1);
        s.view.waveformData = &s.data;
        [s.view setHostPresentation:waveseek::presentationFor(jl::HostSlot::Bar)];
        s.wheel(300, 0, 3);
        s.pinch(250, 1);
        store(config::kKeyZoomEnabled, 0);
        [s.view reloadSettings];
        note("  zoom %.9g", s.view.zoomFactor);
        s.pinch(250, 1);
    }
}

void testConsole(Subject &s) {
    note("# what the console says of phrase markers");
    reset();
    s.make(500, 100);
    draw(s.view);
    draw(s.view);
    store(config::kKeyPhraseMarkers, 1);
    [s.view reloadSettings];
    draw(s.view);
    draw(s.view);
    s.pinch(250, 1.5);
    draw(s.view);
    [s.view setFrameSize:NSMakeSize(100, 100)];
    draw(s.view);
    s.view.phraseGrid = nullptr;
    draw(s.view);
    draw(s.view);
    s.view.trackDuration = 0;
    s.view.phraseGrid = &s.grid;
    draw(s.view);
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        fakeservices::clock = std::make_shared<StandingClock>();
        g_delegate = [InputDelegate new];

        // What would reach the window or wait for the user
        method_setImplementation(class_getClassMethod(NSEvent.class, @selector(modifierFlags)),
                                 imp_implementationWithBlock(^NSEventModifierFlags(id) { return g_flags; }));
        method_setImplementation(class_getInstanceMethod(NSCursor.class, @selector(push)),
                                 imp_implementationWithBlock(^(NSCursor *c) { note("  %s cursor", c == NSCursor.closedHandCursor ? "grabbing" : "another"); }));
        method_setImplementation(class_getClassMethod(NSCursor.class, @selector(pop)),
                                 imp_implementationWithBlock(^(id) { note("  cursor back"); }));
        for (SEL up : { @selector(scrollWheel:), @selector(magnifyWithEvent:) }) {
            class_replaceMethod(NSView.class, up, imp_implementationWithBlock(^(id, id) { note("  left to the views around"); }), "v@:@");
        }
        method_setImplementation(class_getInstanceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:)),
                                 imp_implementationWithBlock(^BOOL(NSMenu *menu, NSMenuItem *, NSPoint at, NSView *) {
            note("  popup at %.3f %.3f", at.x, at.y);
            NSMutableArray<NSMenuItem *> *open = [NSMutableArray array];
            for (NSMenuItem *item in menu.itemArray) {
                note("    %s%s%s", item.separatorItem ? "-" : item.title.UTF8String, item.enabled ? "" : " (off)",
                     item.state == NSControlStateValueOn ? " (chosen)" : "");
                if (item.enabled && item.action) [open addObject:item];
            }
            if (g_choose < 0 || g_choose >= (NSInteger)open.count) return NO;
            NSMenuItem *chosen = open[(NSUInteger)g_choose];
            IMP call = [chosen.target methodForSelector:chosen.action];
            ((void (*)(id, SEL, id))call)(chosen.target, chosen.action, chosen);
            return YES;
        }));

        Subject s;
        NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
        NSData *data = [NSData dataWithContentsOfFile:[here stringByAppendingPathComponent:@"../../../core/wave_seekbar/tests/fixtures/waveform.bin"]];
        const auto track = WaveformData::decompress((const uint8_t *)data.bytes, data.length);
        CHECK(track.has_value(), "the recorded analysis reads");
        if (track) {
            s.data = *track;
            testClicks(s);
            testBar(s);
            testLoopDrag(s);
            testZoom(s);
            testConsole(s);
            s.view.phraseGrid = nullptr;
        }
        referencelines::compare("input.txt", g_log);
    }
    return testsupport::summarize("ViewInputTests");
}
