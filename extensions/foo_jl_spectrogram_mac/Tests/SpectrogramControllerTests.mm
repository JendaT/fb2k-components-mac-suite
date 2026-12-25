//
//  SpectrogramControllerTests.mm
//  foo_jl_spectrogram_mac
//
//  The panel's controller with a view that writes down what it is told, an
//  invented playback and a window that isn't one: which columns come when, by
//  the recorded text (core/spectrogram/tests/fixtures/session.txt), its menu,
//  full screen, and what it does at quit.
//  Run with JL_RECORD=1 to write the file again.
//

// TEST_DEPS: src/UI/SpectrogramController.mm ../../core/spectrogram/fb2k/SpectrogramHost.cpp src/Core/SpectrogramVdsp.cpp ../../shared/mac/MacBridge.mm

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include "spectrogram/fb2k/SpectrogramSource.h"
#include "spectrogram/tests/FakeSource.h"
#include "spectrogram/tests/Recorded.h"
#import "../src/UI/SpectrogramController.h"
#include "StubServices.h"

// How the preferences page tells the panels.
static void tellSettingsChanged() {
    spectrogramSettingsChanged().notify({});
}

__asm__(".linker_option \"-framework\", \"Cocoa\"");
__asm__(".linker_option \"-framework\", \"QuartzCore\"");

namespace stub { static jl::spectrogram::FakePlayback playback; }
std::unique_ptr<jl::spectrogram::AudioSource> jl::spectrogram::makeAudioSource() { return std::make_unique<FakeSource>(stub::playback); }

namespace {
int g_columns = 0;
std::string g_told;       // to the view
bool g_inWindow = false, g_covered = false;
NSMenu* g_menu = nil;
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
static NSWindow* fakeWindow() {
    static FakeWindow* window = [FakeWindow new];
    return g_inWindow ? (NSWindow*)window : nil;
}

@implementation SpectrogramView {
    @public NSInteger _testRows;
    CGFloat _testScale;
}
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    _testRows = 300;
    _testScale = 2;
    return self;
}
- (NSWindow*)window { return fakeWindow(); }
- (CADisplayLink*)displayLinkWithTarget:(id)target selector:(SEL)selector { g_told += " link"; return nil; }
- (void)reloadSettings { g_told += " settings"; }
- (NSInteger)plotRows { return _testRows; }
- (CGFloat)columnsPerPoint { return _testScale; }
- (void)appendColumn:(const float*)levels rows:(NSInteger)rows { if (rows == _testRows) ++g_columns; }
- (void)flushWithPhase:(CGFloat)phase {
    char text[60];
    snprintf(text, sizeof text, "%d at %.6f", std::exchange(g_columns, 0), phase);
    g_told += text;
}
- (void)clear { g_told += " clear"; }
@end

@interface SpectrogramController (Tests)
- (void)tickAt:(CFTimeInterval)host;
@end

@interface NSView (SpectrogramControllerTests)
@end
@implementation NSView (SpectrogramControllerTests)
- (NSWindow*)jlt_window { return fakeWindow(); }
@end
@interface NSMenu (SpectrogramControllerTests)
@end
@implementation NSMenu (SpectrogramControllerTests)
- (BOOL)jlt_popUpMenuPositioningItem:(NSMenuItem*)item atLocation:(NSPoint)at inView:(NSView*)view { g_menu = self; return YES; }
@end

namespace {
void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}
void prepare() {
    static const bool once = [] {
        swap(NSView.class, @selector(window), @selector(jlt_window));
        swap(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:),
             @selector(jlt_popUpMenuPositioningItem:atLocation:inView:));
        return true;
    }();
    (void)once;
    fb2k::configStore::get()->values.clear();
    stub::playback = {};
    stub::log.clear();
    g_told.clear();
    g_columns = 0;
    g_inWindow = g_covered = false;
}
void store(const char* key, int64_t value) {
    fb2k::configStore::get()->values[std::string("foo_jl_spectrogram.") + key] = value;
    tellSettingsChanged();
}
SpectrogramController* panel(NSDictionary* parameters = nil) {
    SpectrogramController* c = [[SpectrogramController alloc] initWithParameters:parameters];
    (void)c.view;
    return c;
}
void enter(SpectrogramController* c) { g_inWindow = true; [c spectrogramViewDidMoveToWindow:c.spectrogramView]; }
void leave(SpectrogramController* c) { g_inWindow = false; [c spectrogramViewDidMoveToWindow:c.spectrogramView]; }
void openMenu(SpectrogramController* c) { [c spectrogramViewRequestsContextMenu:c.spectrogramView atPoint:NSZeroPoint]; }
std::string menuText() {
    std::string out;
    for (NSMenuItem* i in g_menu.itemArray)
        out += i.separatorItem ? "|" : std::string(i.title.UTF8String) + (i.state == NSControlStateValueOn ? "*" : "") + (i.enabled ? "," : "-,");
    return out;
}
void choose(NSString* title) {
    NSMenuItem* i = [g_menu itemWithTitle:title];
    CHECK(i.target != nil);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [i.target performSelector:i.action withObject:i];
#pragma clang diagnostic pop
}

struct Panel {
    SpectrogramController* c;
    void tick(double host) { [c tickAt:host]; }
    void enter() { ::enter(c); }
    void leave() { ::leave(c); }
    void hide() { [c viewDidDisappear]; }
    void freeze() { openMenu(c); choose(@"Freeze"); }
    void picture(int rows, double scale) { c.spectrogramView->_testRows = rows; c.spectrogramView->_testScale = scale; }
    void scrollSpeed(int v) { store("scroll_speed", v); }
    void fftSize(int v) { store("fft_size", v); }
    void channel(int v) { store("channel", v); }
    std::string took() {
        std::string out = std::exchange(g_told, {});
        for (const std::string word : {" settings", " link"})
            for (size_t at; (at = out.find(word)) != std::string::npos;) out.erase(at, word.size());
        return out;
    }
};
}

TEST(columnsAreTheRecordedOnes) {
    @autoreleasepool {
        prepare();
        Panel p{panel()};
        jl::spectrogram::checkRecorded(__FILE__, "/../../../core/spectrogram/tests/fixtures/session.txt",
                                       jl::spectrogram::sessionScript(p, stub::playback));
        g_inWindow = false;   // AppKit frees the views, and asks more of a window
    }
}

TEST(aCoveredWindowStartsTheClockAgain) {
    @autoreleasepool {
        prepare();
        SpectrogramController* c = panel();
        enter(c);
        stub::playback.time = 5;
        for (int i = 0; i < 5; ++i) { stub::playback.time += 0.016; [c tickAt:i * 0.016]; }
        CHECK(g_told.find("2 at") != std::string::npos || g_told.find("1 at") != std::string::npos
              || g_told.find("3 at") != std::string::npos);
        g_told.clear();
        g_covered = true;
        [c tickAt:0.08];
        CHECK_EQ(g_told, "");
        g_covered = false;
        stub::playback.time += 0.016;
        [c tickAt:0.096];
        CHECK_EQ(g_told, "0 at 0.000000");
        g_told.clear();
        g_inWindow = false;
        [c tickAt:0.112];
        CHECK_EQ(g_told, "");
    }
}

TEST(theMenu) {
    @autoreleasepool {
        prepare();
        SpectrogramController* c = panel();
        openMenu(c);
        CHECK_EQ(menuText(), "Full Screen,|Freeze,Clear,|Preferences...,");
        choose(@"Freeze");
        openMenu(c);
        CHECK_EQ(menuText(), "Full Screen,|Freeze*,Clear,|Preferences...,");
        choose(@"Freeze");
        openMenu(c);
        CHECK_EQ(menuText(), "Full Screen,|Freeze,Clear,|Preferences...,");
        g_told.clear();
        choose(@"Clear");
        CHECK_EQ(g_told, " clear");
        choose(@"Preferences...");
        CHECK_EQ(stub::log, "preferences 8C4E1D27;");
    }
}

TEST(theHostDecidesTheFrame) {
    @autoreleasepool {
        prepare();
        SpectrogramController* classic = panel();
        CHECK_EQ(classic.view.layer.cornerRadius, 6.0);
        CHECK(classic.view.layer.masksToBounds);
        CHECK_EQ(classic.view.constraints.count, 2u);
        CHECK(!classic.spectrogramView.hostTransparent);
        CHECK(!classic.spectrogramView.ignoresColourMode);
        SpectrogramController* shell = panel(@{@"jl_host": @"shell", @"jl_slot": @"pane"});
        CHECK_EQ(shell.view.layer.cornerRadius, 0.0);
        CHECK(!shell.view.layer.masksToBounds);
        CHECK_EQ(shell.view.constraints.count, 0u);
        CHECK(shell.spectrogramView.hostTransparent);
        CHECK(shell.spectrogramView.ignoresColourMode);
    }
}

TEST(aGoneControllerIsNotToldOfSettings) {
    prepare();
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) SpectrogramController* c = panel();
        g_told.clear();
        store("fft_size", 1024);
        CHECK_EQ(g_told, " settings");
    }
    g_told.clear();
    store("fft_size", 2048);
    CHECK_EQ(g_told, "");
}

// The last one: after quit nothing runs any more.
TEST(quitReleasesTheStreams) {
    @autoreleasepool {
        prepare();
        SpectrogramController *one = panel(), *two = panel();
        @autoreleasepool { SpectrogramController* gone = panel(); enter(gone); gone = nil; g_inWindow = false; }
        enter(one);
        enter(two);
        stub::playback.trace.clear();
        CHECK_EQ(stub::services<initquit>().size(), 1u);
        stub::services<initquit>()[0]->on_quit();
        CHECK_EQ(stub::playback.trace, " released released");
        stub::playback.trace.clear();
        g_told.clear();
        [one tickAt:1];
        enter(one);
        [one spectrogramViewDidUnhide:one.spectrogramView];
        [one viewDidAppear];
        g_inWindow = false;
        CHECK_EQ(stub::playback.trace, "");
        CHECK_EQ(g_told, "");
    }
}
