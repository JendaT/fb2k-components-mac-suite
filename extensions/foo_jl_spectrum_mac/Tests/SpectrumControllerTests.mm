//
//  SpectrumControllerTests.mm
//  foo_jl_spectrum_mac
//
//  The panel's controller with a view that writes down what it is told, an
//  invented playback and a window that isn't one: what it draws when, against
//  the recorded text (core/spectrum/tests/fixtures/session.txt), its menu, its
//  frame, and what it does at quit.
//
// TEST_DEPS: ../../core/spectrum/fb2k/SpectrumSource.cpp ../../core/spectrum/fb2k/SpectrumHost.cpp ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include "common/tests/Fakes.h"
#include "spectrum/tests/Recorded.h"
#include "spectrum/tests/SessionScript.h"
#include "../src/Integration/SpectrumServices.h"

static double g_now = 0;             // the screen's time
static CFTimeInterval screenTime() { return g_now; }
#define CACurrentMediaTime screenTime
#include "../src/UI/SpectrumController.mm"
#undef CACurrentMediaTime

namespace {
session::Playback *g_playback = nullptr;
bool g_inWindow = false, g_covered = false;
bool g_glowing = false;              // LED segments
int g_redraws = 0;                   // asked for without new levels
NSInteger g_width = 40;
NSMenu *g_menu = nil;
std::shared_ptr<jl::ManualClock> g_clock = std::make_shared<jl::ManualClock>();

class Stream : public visualisation_stream_v2 {
public:
    Stream() { g_playback->opened(); }
    ~Stream() { if (g_playback) g_playback->closed(); }
    bool get_absolute_time(double &time) override { return g_playback->stream.time(time); }
    bool get_chunk_absolute(audio_chunk_impl &chunk, double from, double length) override {
        auto &s = g_playback->stream;
        if (!s.read(from, length)) return false;
        chunk.samples = s.samples.data();
        chunk.frames = s.frames;
        chunk.channels = s.channels;
        chunk.rate = s.rate;
        return true;
    }
    void request_backlog(double) override {}
};

// The console's lines, in the words of the script.
void tellConsole() {
    std::istringstream console(std::exchange(stub::log, {}));
    for (std::string line; std::getline(console, line);) {
        int ms = 0;
        if (std::sscanf(line.c_str(), "[Spectrum] stream ready after %d ms", &ms) == 1) g_playback->ready(ms);
        else if (std::sscanf(line.c_str(), "[Spectrum] first live frame %d ms after shown", &ms) == 1) g_playback->firstLive(ms);
        else CHECK_EQ(line, "");
    }
}
}

SpectrumServices &spectrumServices() {
    static SpectrumServices services{jl::makeMemorySettings(), g_clock, {}};
    return services;
}

// What the controller asks of a window.
@interface FakeWindow : NSObject
@property (nonatomic, readonly) NSWindowOcclusionState occlusionState;
@end
@implementation FakeWindow
- (NSWindowOcclusionState)occlusionState { return g_covered ? 0 : NSWindowOcclusionStateVisible; }
- (NSRect)convertRectToBacking:(NSRect)r { return r; }
- (NSRect)convertRectFromBacking:(NSRect)r { return r; }
@end
static NSWindow *fakeWindow() {
    static FakeWindow *window = [FakeWindow new];
    return g_inWindow ? (NSWindow *)window : nil;
}
@interface NSView (SpectrumControllerTests)
@end
@implementation NSView (SpectrumControllerTests)
- (NSWindow *)jlt_window { return fakeWindow(); }
@end
@interface NSMenu (SpectrumControllerTests)
@end
@implementation NSMenu (SpectrumControllerTests)
- (BOOL)jlt_popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)at inView:(NSView *)view { g_menu = self; return YES; }
@end

// The display link, turned by hand.
@interface FakeLink : NSObject
@property (nonatomic) CFTimeInterval timestamp;
@property (nonatomic) CAFrameRateRange preferredFrameRateRange;
@property (nonatomic, strong) id target;
@property (nonatomic) SEL selector;
@end
static FakeLink *g_link = nil;
@implementation FakeLink
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {}
- (void)invalidate { if (g_link == self) g_link = nil; }
@end

@implementation SpectrumView
- (NSWindow *)window { return fakeWindow(); }
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector {
    g_link = [FakeLink new];
    g_link.target = target;
    g_link.selector = selector;
    return (CADisplayLink *)g_link;
}
- (void)reloadSettings {}
- (NSInteger)autoBarCount { return g_width; }
- (BOOL)isGlowing { return g_glowing; }
- (void)setNeedsDisplay:(BOOL)needs { g_redraws++; }
- (void)setSampleRate:(double)rate { g_playback->rate(rate); }
- (void)clearBars { g_playback->clear(); }
- (void)setBarsData:(const float *)bars shadow:(const float *)shadow peaks:(const float *)peaks side:(const float *)side count:(NSInteger)count {
    tellConsole();
    g_playback->levels(bars, shadow, peaks, side, (size_t)count);
}
@end

namespace {
void swap(Class type, SEL a, SEL b) { method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b)); }
void prepare(session::Playback &playback) {
    static const bool once = [] {
        swap(NSView.class, @selector(window), @selector(jlt_window));
        swap(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), @selector(jlt_popUpMenuPositioningItem:atLocation:inView:));
        return true;
    }();
    (void)once;
    g_playback = &playback;
    stub::makeStream = [] { return std::shared_ptr<visualisation_stream_v2>(std::make_shared<Stream>()); };
    stub::log.clear();
    spectrumServices().settings = jl::makeMemorySettings();
    g_inWindow = g_covered = g_glowing = false;
    g_link = nil;
    g_width = 40;
}
SpectrumController *panel(NSDictionary *parameters = nil) {
    SpectrumController *c = [[SpectrumController alloc] initWithParameters:parameters];
    (void)c.view;
    return c;
}

struct Panel {
    SpectrumController *c;
    void now(double t) { g_now = t; }
    void enter() { g_inWindow = true; [c spectrumViewDidMoveToWindow:c.spectrumView]; }
    void leave() { g_inWindow = false; [c spectrumViewDidMoveToWindow:c.spectrumView]; }
    void show() { [c viewDidAppear]; }
    void hide() { [c viewDidDisappear]; }
    void cover(bool on) { g_covered = on; }
    void frame(double t) {
        g_now = t;
        stub::playing = g_playback->stream.playing;
        stub::paused = g_playback->paused;
        FakeLink *link = g_link;
        link.timestamp = t;
        if (link) ((void (*)(id, SEL, id))[link.target methodForSelector:link.selector])(link.target, link.selector, link);
        tellConsole();
    }
    void width(int bars) { g_width = bars; [c spectrumView:c.spectrumView autoBarCountChanged:bars]; }
    void store(const std::string &key, int value) {
        spectrumServices().settings->setInt("foo_jl_spectrum." + key, value);
        spectrumServices().settingsChanged.notify({});
    }
};

std::string menuText() {
    std::string out;
    for (NSMenuItem *i in g_menu.itemArray) out += i.separatorItem ? "|" : std::string(i.title.UTF8String) + (i.enabled ? "," : "-,");
    return out;
}
void choose(NSString *title) {
    NSMenuItem *i = [g_menu itemWithTitle:title];
    CHECK(i.target != nil);
    ((void (*)(id, SEL, id))[i.target methodForSelector:i.action])(i.target, i.action, i);
}
}

TEST(sessionAsRecorded) {
    session::Playback playback;
    @autoreleasepool {
        prepare(playback);
        Panel p{panel()};
        const std::string told = session::script(p, playback, [](double s) { g_clock->advance(std::chrono::duration_cast<jl::MonoTime>(std::chrono::duration<double>(s))); });
        record::compareWithFile([[@(__FILE__) stringByDeletingLastPathComponent] stringByAppendingString:@"/../../../core/spectrum/tests/fixtures/session.txt"].UTF8String, told);
        p.leave();   // AppKit frees the views, and asks more of a window
    }
    g_playback = nullptr;
}

TEST(theMenu) {
    session::Playback playback;
    @autoreleasepool {
        prepare(playback);
        SpectrumController *c = panel();
        [c spectrumViewRequestsContextMenu:c.spectrumView atPoint:NSZeroPoint];
        CHECK_EQ(menuText(), "Full Screen,Reset Peaks,|Preferences...,");
        choose(@"Preferences...");
        CHECK_EQ(stub::log, "preferences 2F9A7C41");
    }
    g_playback = nullptr;
}

// In silence nothing is drawn, but for LED segments that still glow.
TEST(anAfterglowGetsFrames) {
    session::Playback playback;
    playback.stream.playing = false;
    @autoreleasepool {
        prepare(playback);
        Panel p{panel()};
        p.enter();
        p.show();
        double now = 1;
        const auto redraws = [&] { g_redraws = 0; p.frame(now += 1 / 60.0); return g_redraws; };
        redraws();
        CHECK_EQ(redraws(), 0);
        g_glowing = true;
        CHECK_EQ(redraws(), 1);
        CHECK_EQ(redraws(), 1);
        p.cover(true);
        CHECK_EQ(redraws(), 0);
        p.cover(false);
        g_glowing = false;
        CHECK_EQ(redraws(), 0);
        p.leave();
    }
    g_playback = nullptr;
}

TEST(aClickOrTheMenuRestartsHeldPeaks) {
    for (const bool click : {true, false}) {
        session::Playback playback;
        @autoreleasepool {
            prepare(playback);
            playback.stream.now = 10;
            Panel p{panel()};
            p.store("smoothing_mode", jl::spectrum::SmoothingPeak);
            p.store("peak_hold_forever", 1);
            p.enter();
            double now = 1;
            const auto frames = [&](int count) {
                playback.told.clear();
                for (int i = 0; i < count; ++i) p.frame(now += 1 / 60.0);
                return playback.told;
            };
            frames(20);
            playback.stream.playing = false;
            frames(1500);
            CHECK_EQ(frames(5), "");
            if (click) {
                [p.c spectrumViewRequestsPeakReset:p.c.spectrumView];
            } else {
                [p.c spectrumViewRequestsContextMenu:p.c.spectrumView atPoint:NSZeroPoint];
                choose(@"Reset Peaks");
            }
            CHECK_EQ(frames(5), " levels 40 0.000 0.000 0.000 -");
            p.leave();
        }
        g_playback = nullptr;
    }
}

TEST(theHostDecidesTheFrame) {
    session::Playback playback;
    @autoreleasepool {
        prepare(playback);
        SpectrumController *classic = panel();
        CHECK_EQ(classic.view.layer.cornerRadius, 6.0);
        CHECK(classic.view.layer.masksToBounds);
        CHECK_EQ(classic.view.constraints.count, 2u);
        CHECK(!classic.spectrumView.hostTransparent);
        CHECK(!classic.spectrumView.ignoresColourMode);
        CHECK(classic.view.appearance == nil);
        Panel{classic}.store("color_mode", 2);
        CHECK_EQ(classic.view.appearance.name.UTF8String, NSAppearanceNameDarkAqua.UTF8String);
        Panel{classic}.store("color_mode", 1);
        CHECK_EQ(classic.view.appearance.name.UTF8String, NSAppearanceNameAqua.UTF8String);
        Panel{classic}.store("glass_background", 1);
        CHECK_EQ(classic.view.subviews.count, 2u);
        SpectrumController *shell = panel(@{@"jl_host" : @"shell", @"jl_slot" : @"pane"});
        CHECK_EQ(shell.view.layer.cornerRadius, 0.0);
        CHECK(!shell.view.layer.masksToBounds);
        CHECK_EQ(shell.view.constraints.count, 0u);
        CHECK(shell.spectrumView.hostTransparent);
        CHECK(shell.spectrumView.ignoresColourMode);
        CHECK(shell.view.appearance == nil);
        CHECK_EQ(shell.view.subviews.count, 1u);
        Panel{classic}.store("glass_background", 0);
        CHECK_EQ(classic.view.subviews.count, 1u);
        Panel{classic}.store("color_mode", 0);
        CHECK(classic.view.appearance == nil);
    }
    g_playback = nullptr;
}

// The last one: after quit nothing runs any more.
TEST(quitReleasesTheStreams) {
    session::Playback playback;
    @autoreleasepool {
        prepare(playback);
        SpectrumController *one = panel(), *two = panel();
        @autoreleasepool { __attribute__((objc_precise_lifetime)) SpectrumController *gone = panel(); Panel{gone}.enter(); g_inWindow = false; }
        Panel{one}.enter();
        Panel{two}.enter();
        playback.told.clear();
        CHECK_EQ(stub::services<initquit>().size(), 1u);
        stub::services<initquit>()[0]->on_quit();
        CHECK_EQ(playback.told, " close close");
        CHECK(g_link == nil);
        playback.told.clear();
        Panel{one}.enter();
        Panel{one}.show();
        [one spectrumViewDidUnhide:one.spectrumView];
        CHECK(g_link == nil);
        [one tickAt:g_now + 1];
        CHECK_EQ(playback.told, "");
        g_inWindow = false;
    }
    g_playback = nullptr;
}
