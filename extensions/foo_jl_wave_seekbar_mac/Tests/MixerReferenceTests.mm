//
//  MixerReferenceTests.mm
//  foo_wave_seekbar_mac
//
//  The real view's mixer against the real loop engine: the scenarios of
//  core's MixerBench.h, line by line against what was recorded beside core's
//  tests (mixer.txt, which core's own test reads too), and a zoomed view that
//  follows the cursor through clicks and jumps (follow.txt).
//
//  WAVESEEK_RECORD=1 build/tests/MixerReferenceTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: src/Core/WaveformData.cpp src/Core/ColumnAggregator.cpp src/Core/ThemeTokens.cpp src/Core/TrackAnalyzer.cpp src/UI/CursorEffectPainter.mm ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -framework Accelerate -framework ImageIO -lz
//

#include "FakeHost.h"
#include "FakeServices.h"
#include "ReferenceLines.h"
#include "TestSupport.h"
#include "../../../core/wave_seekbar/tests/MixerBench.h"

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

static mixerbench::Bench *&g_bench = mixerbench::current;

static CFAbsoluteTime benchTime() { return g_bench ? g_bench->now() : 0.0; }
#define CFAbsoluteTimeGetCurrent benchTime
#include "../src/UI/WaveformSeekbarView.mm"
#undef CFAbsoluteTimeGetCurrent

// The loop DSP is the bench's
namespace jl::wave_seekbar::beatloop {
bool running() { return g_bench && g_bench->dsp; }
uint64_t armSeek(double target, const LoopAction *then, double playFrom) { return g_bench->armSeek(target, then, playFrom); }
uint64_t act(LoopAction action) { return g_bench->act(action); }
void sync(uint64_t epoch, double t0) { g_bench->sync(epoch, t0); }
Status status() { return g_bench->status(); }
double playedSinceSeek() { return g_bench->playedSinceSeek(); }
void releaseClock() { g_bench->releaseClock(); }
void setLowLatency(const void *owner, bool on) { if (g_bench) g_bench->setLowLatency(owner, on); }
void setReserve(const void *owner, double seconds, double cap) { g_bench->setReserve(owner, seconds, cap); }
void clearReserve(const void *owner) { if (g_bench) g_bench->clearReserve(owner); }
int outputBufferMs() { return 100; }
}

@interface FakeEvent : NSObject
@property NSPoint locationInWindow;
@property CGFloat magnification;
@property NSEventModifierFlags modifierFlags;
@end
@implementation FakeEvent
@end

static NSEvent *eventAt(double x, bool option = false) {
    FakeEvent *e = [FakeEvent new];
    e.locationInWindow = NSMakePoint(x, 60.0);      // above the bar
    e.modifierFlags = option ? NSEventModifierFlagOption : 0;
    return (NSEvent *)e;
}

// The keys held while a control is clicked
static NSEventModifierFlags g_flags = 0;

@interface MixerDelegate : NSObject <WaveformSeekbarViewDelegate>
@end
@implementation MixerDelegate
- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time { g_bench->seek(time); }
- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view { return g_bench->position(); }
@end

@interface WaveformSeekbarView (Bench)
- (std::string)benchState;
- (waveseek::ZoomRange)benchZoom;
- (void)benchJump:(int)beats movingLoop:(bool)option;   // as many as the size menu doesn't have
@end
@implementation WaveformSeekbarView (Bench)
- (std::string)benchState {
    std::string out = "size " + std::to_string(_mixer->beatSize()) + (_mixer->snap() ? " snap" : "");
    const auto text = [](const waveseek::BeatLoop &loop) {
        return mixerbench::Bench::number(loop.start) + "-" + mixerbench::Bench::number(loop.end) + " #" + std::to_string(loop.firstBeat);
    };
    if (_mixer->loop().active()) out += " loop " + text(_mixer->loop());
    if (_mixer->loopDragging()) out += " drag " + text(_mixer->shownLoop());
    return out;
}
- (waveseek::ZoomRange)benchZoom { return _zoom; }
- (void)benchJump:(int)beats movingLoop:(bool)option {
    _mixer->jump(beats, option);
}
@end

namespace {

namespace config = waveform_config;

const WaveformData &waveform() {
    static const WaveformData made = [] {
        NSString *here = [@(__FILE__) stringByDeletingLastPathComponent];
        NSData *data = [NSData dataWithContentsOfFile:[here stringByAppendingPathComponent:@"../../../core/wave_seekbar/tests/fixtures/waveform.bin"]];
        return WaveformData::decompress((const uint8_t *)data.bytes, data.length).value();
    }();
    return made;
}

// The bench's grid as BPM Analyzer gives it
waveseek::PhraseGrid phraseGrid(const mixerbench::Grid &grid) {
    const jl_bar_stat good{ 0, 4, 64, 0 };
    waveseek::PhraseGrid g;
    g.summary.bpm = grid.bpm;
    g.summary.anchor_seconds = grid.anchor;
    g.summary.tempo_strength = 0.9f;
    g.summary.phrase_confidence = 0.8f;
    g.bars.assign(grid.kBars, good);
    if (!grid.change) return g;
    jl_grid_section a = jl_master_section(g.summary, grid.kFirstBars), b = a;
    b.start_seconds = b.anchor_seconds = grid.anchor2;
    b.bpm = grid.bpm2;
    b.first_bar = a.bar_count;
    b.bar_count = grid.kSecondBars;
    g.sections = { a, b };
    g.sectionBars.assign(a.bar_count + b.bar_count, good);
    return g;
}

class ViewSeekbar final : public mixerbench::Seekbar {
public:
    ViewSeekbar(mixerbench::Bench &bench, double width = mixerbench::kWidth) {
        g_bench = &bench;
        bench.collect = [&bench] {
            auto &lines = fakehost::consoleLines.lines;
            for (const std::string &l : lines) bench.add("  console: " + l);
            lines.clear();
        };
        @autoreleasepool {
            store(config::kKeyLevelScale, 0);
            _delegate = [MixerDelegate new];
            _view = [[WaveformSeekbarView alloc] initWithFrame:NSMakeRect(0, 0, width, 90)];
            _view.delegate = _delegate;
            CHECK([_view waveformRect].size.width == width && [_view waveformRect].origin.x == 0, "the waveform is as wide as the view");
        }
    }
    ~ViewSeekbar() override {
        __weak WaveformSeekbarView *left = _view;
        @autoreleasepool { _view = nil; }
        CHECK(left == nil, "the view went");
        g_bench = nullptr;
    }

    void settings(const mixerbench::Settings &s) override {
        store(config::kKeyControlsMode, s.mixer ? config::ControlsMixer : config::ControlsNone);
        store(config::kKeyBeatSize, s.beatSize);
        store(config::kKeySnapToBeat, s.snap);
        store(config::kKeyPhraseFollowGrid, s.follow);
        @autoreleasepool { [_view reloadSettings]; }
    }
    void track(double duration, const mixerbench::Grid *grid) override {
        @autoreleasepool {
            _view.waveformData = duration > 0.0 ? &waveform() : nullptr;
            _view.trackDuration = duration;
            const auto old = std::move(_grid);
            if (grid) _grid = std::make_unique<waveseek::PhraseGrid>(phraseGrid(*grid));
            _view.phraseGrid = _grid.get();
        }
    }
    void playing(bool on) override { _view.playing = on; }
    void check(double position) override {
        @autoreleasepool {
            [_view followLoopAt:position];
            position = [_view displayedTimeFor:position];
            if (_view.trackDuration > 0) _view.playbackPosition = position / _view.trackDuration;
        }
    }
    void seeked(double seconds) override {
        if ([_view ownSeekPendingFor:seconds]) return;
        if (_view.trackDuration > 0) _view.playbackPosition = seconds / _view.trackDuration;
    }
    void checksStopped() override { [_view positionChecksStopped]; }
    void hover(bool on) override {
        @autoreleasepool { on ? [_view mouseEntered:eventAt(600)] : [_view mouseExited:eventAt(600)]; }
    }
    void press(double x, bool option) override { @autoreleasepool { [_view mouseDown:eventAt(x, option)]; } }
    void drag(double x) override { @autoreleasepool { [_view mouseDragged:eventAt(x)]; } }
    void release() override { @autoreleasepool { [_view mouseUp:eventAt(0)]; } }
    void jump(int beats, bool option) override {
        g_flags = option ? NSEventModifierFlagOption : 0;
        @autoreleasepool {
            switch (beats) {
                case 32: press(BarControlForward32); break;
                case 16: press(BarControlForward16); break;
                case -32: press(BarControlBack32); break;
                case -16: press(BarControlBack16); break;
                default: [_view benchJump:beats movingLoop:option];
            }
        }
        g_flags = 0;
    }
    void size(int beats) override {
        @autoreleasepool {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
            item.tag = beats;
            [_view sizeChosen:item];
            CHECK(config::settingsStore().getInt(config::kKeyBeatSize, 0) == beats, "the size is stored");
        }
    }
    void loop() override { @autoreleasepool { press(BarControlLoop); } }
    void snap() override {
        const bool on = config::settingsStore().getBool(config::kKeySnapToBeat, false);
        @autoreleasepool { press(BarControlSnap); }
        CHECK(config::settingsStore().getBool(config::kKeySnapToBeat, on) != on, "Snap is stored");
    }
    double cursor() override { return _view.playbackPosition * mixerbench::kDuration; }
    std::string state() override { return _state ? _state(_view) : [_view benchState]; }

    WaveformSeekbarView *view() { return _view; }
    std::function<std::string(WaveformSeekbarView *)> _state;

private:
    static void store(const char *key, int64_t value) { config::settingsStore().setInt(key, value); }
    void press(BarControl control) {
        BarSegment segment;
        segment.control = control;
        [_view performBarControl:segment];
    }

    WaveformSeekbarView *_view;
    MixerDelegate *_delegate;
    std::unique_ptr<waveseek::PhraseGrid> _grid;
};

void testBenchGrid() {
    TEST_CASE("the bench's grid is the real one");
    for (bool change : { false, true }) {
        mixerbench::Grid grid;
        grid.change = change;
        const waveseek::PhraseGrid real = waveseek::trustedGrid(phraseGrid(grid));
        CHECK(real.hasSections() == change, "its sections are trusted");
        for (bool follow : { false, true }) {
            CHECK(waveseek::beatTimes(real, 120.0, follow) == grid.beats(120.0, follow), "beats");
            CHECK(waveseek::loopPhraseStarts(real, 16, follow) == grid.phraseStarts(follow), "phrase starts");
            for (double t : { 0.0, 59.9, 60.24, 60.25, 119.0 }) {
                const waveseek::GridAt at = waveseek::gridAt(real, t, follow);
                CHECK(at.bpm == grid.at(t, follow).first && at.anchorSeconds == grid.at(t, follow).second, "grid at");
            }
        }
    }
}

// Core's numbers in the console are the SDK's
void testConsoleNumbers() {
    TEST_CASE("console numbers");
    const double special[] = { 0.0, -0.0, 0.005, 0.015, 1.005, -0.001, -0.125, 2.675, 99.995, 119.9995, 1e9, NAN };
    for (int places = 1; places <= 3; ++places) {
        const auto same = [&](double v) {
            const std::string core = jl::wave_seekbar::consoleNumber(v, places), sdk = pfc::format_float(v, 0, places).get_ptr();
            CHECK(core == sdk, (core + " for the SDK's " + sdk).c_str());
        };
        for (double v : special) same(v);
        for (int i = -300; i < 3000; ++i) same(i * 0.0437 + 0.0005 * (i % 7));
    }
}

// Zoomed in with the view following: the cursor's place across it
void testFollowing() {
    using namespace mixerbench;
    std::string log;
    for (const int mode : { config::FollowCursor, config::FollowCentre }) {
        for (const bool dsp : { true, false }) {
            config::settingsStore().setInt(config::kKeyZoomFollow, mode);
            Bench bench;
            bench.dsp = dsp;
            auto seekbar = std::make_unique<ViewSeekbar>(bench);
            bench.seekbar = seekbar.get();
            seekbar->_state = [](WaveformSeekbarView *view) {
                const waveseek::ZoomRange zoom = [view benchZoom];
                return "view " + Bench::number(zoom.start * kDuration) + " cursor across " + Bench::number(zoom.acrossOf(view.playbackPosition));
            };
            bench.note("# %s %s", mode == config::FollowCentre ? "centred" : "following", dsp ? "with the DSP" : "by seeking");
            Grid grid;
            mixerbench::Settings settings;
            settings.snap = true;
            seekbar->settings(settings);
            seekbar->track(kDuration, &grid);
            bench.start(30.0);
            seekbar->hover(true);
            bench.run(1.0);
            bench.user("zoom", [&] {
                FakeEvent *pinch = (FakeEvent *)eventAt(300);
                pinch.magnification = 2.0;
                [seekbar->view() magnifyWithEvent:(NSEvent *)pinch];
            });
            bench.run(1.5);
            const auto click = [&](double x) {
                bench.user("click", [&] { seekbar->press(x, false); });
                seekbar->release();
            };
            click(400);
            bench.run(1.0);
            bench.user("jump 16", [&] { seekbar->jump(16, false); });
            bench.run(1.0);
            bench.user("loop", [&] { seekbar->loop(); });
            bench.run(0.5);
            bench.user("move 8", [&] { seekbar->jump(8, true); });
            bench.run(0.5);
            click(1100);
            bench.run(1.0);
            bench.user("zoom", [&] {
                FakeEvent *pinch = (FakeEvent *)eventAt(500);
                pinch.magnification = -0.5;
                [seekbar->view() magnifyWithEvent:(NSEvent *)pinch];
            });
            bench.seekElsewhere(90.0);
            bench.run(1.0);
            log += bench.log;
        }
    }
    config::settingsStore().setInt(config::kKeyZoomFollow, config::FollowNone);
    referencelines::compare("follow.txt", log);
}

}  // namespace

int main() {
    @autoreleasepool {
        fakehost::start();
        fakeservices::clock = std::make_shared<mixerbench::BenchClock>();
        fakeservices::executor = std::make_shared<mixerbench::BenchExecutor>();
        Method flags = class_getClassMethod(NSEvent.class, @selector(modifierFlags));
        method_setImplementation(flags, imp_implementationWithBlock(^NSEventModifierFlags(id) { return g_flags; }));
        testBenchGrid();
        testConsoleNumbers();
        const std::string log = mixerbench::play([](mixerbench::Bench &bench) { return std::make_unique<ViewSeekbar>(bench); });
        referencelines::compare("../../../../../core/wave_seekbar/tests/fixtures/mixer.txt", log);
        testFollowing();
    }
    return testsupport::summarize("MixerReferenceTests");
}
