//
//  SeekbarControllerTests.mm
//  foo_wave_seekbar_mac
//
//  The real view controller around the real view, line by line against what
//  was recorded in Tests/fixtures/reference/controller.txt: tracks, waveforms,
//  fine detail and beat grids that come, are late or belong to another track,
//  position checks, the watchdog, locked sizes, JL Shell's slots, the context
//  menu, and what is asked of foobar2000. foobar2000, the waveform service and
//  BPM Analyzer are stand-ins; no timer runs by itself. With a GPU design:
//  DesignScenario.h against designs.txt.
//
//  WAVESEEK_RECORD=1 build/tests/SeekbarControllerTests records anew.
//
// TEST_SDK: yes
// TEST_DEPS: src/UI/SeekbarPainter.mm src/UI/DesignPanelMac.mm ../../core/fb2k/SdkServices.cpp ../../shared/mac/MacClock.cpp ../../shared/mac/MacExecutor.mm ../../shared/mac/MacText.mm ../../shared/mac/MacBridge.mm ../../shared/mac/MacCanvas.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -framework Accelerate -framework ImageIO -lz
//

#include "ReferenceLines.h"
#include "ReferenceView.h"
#include "wave_seekbar/fb2k/PlaybackEvents.cpp"
#include "wave_seekbar/fb2k/SeekbarHost.cpp"
#include "FakeDesigns.h"
#include "../src/UI/WaveformSeekbarController.mm"

#import <objc/runtime.h>

#include <cstdarg>
#include <map>
#include <set>

namespace config = waveform_config;

namespace {

std::string g_log;
size_t g_consoleRead = 0;

__attribute__((format(printf, 1, 2))) void note(const char *format, ...) {
    char text[600];
    va_list args;
    va_start(args, format);
    std::vsnprintf(text, sizeof text, format, args);
    va_end(args);
    g_log += std::string(text) + "\n";
}

// MARK: - Timers

// The position checks and the watchdog, whoever makes them
struct TestTimer {
    double interval;
    std::function<void()> fire;
    std::function<bool()> on;
};
std::vector<TestTimer> g_timers;

// The watchdog, or a design's view that isn't shown: both wait 10 s
bool isWatchdog(const TestTimer &t) { return t.interval > 1.0; }
bool isCheck(const TestTimer &t) { return t.interval < 1.0; }
bool timerOn(bool watchdog) {
    return std::ranges::any_of(g_timers, [&](const TestTimer &t) { return (watchdog ? isWatchdog(t) : isCheck(t)) && t.on(); });
}
void fire(bool watchdog) {
    const std::vector<TestTimer> now = g_timers;
    for (const TestTimer &t : now) if ((watchdog ? isWatchdog(t) : isCheck(t)) && t.on()) t.fire();
}
double checksEvery() {
    for (const TestTimer &t : g_timers) if (isCheck(t) && t.on()) return t.interval;
    return 0;
}

struct TestExecutor final : jl::Executor {
    std::vector<jl::Task> main;
    bool onMain() const override { return NSThread.isMainThread; }
    void postMain(jl::Task t) override { main.push_back(std::move(t)); }
    void post(jl::Priority, jl::Task) override {}
    std::shared_ptr<jl::Lane> makeLane(std::string, jl::Priority, int) override { return nullptr; }
    jl::TimerToken after(jl::Millis delay, jl::Task t, jl::WhileTracking) override {
        const auto alive = std::make_shared<bool>(true);
        g_timers.push_back({ (double)delay.count() / 1000.0, [alive, t] { *alive = false; t(); }, [alive] { return *alive; } });
        return jl::TimerToken([alive] { *alive = false; });
    }
    jl::TimerToken every(jl::Millis, jl::Millis, jl::Task, jl::WhileTracking) override { return {}; }
    jl::TimerToken atWall(jl::WallTime, jl::Task) override { return {}; }
    void parallelFor(std::size_t, const std::function<void(std::size_t)> &) override {}
};
const auto g_executor = std::make_shared<TestExecutor>();

}  // namespace

@interface NSTimer (SeekbarControllerTests)
@end
@implementation NSTimer (SeekbarControllerTests)
+ (NSTimer *)jlt_scheduledTimerWithTimeInterval:(NSTimeInterval)interval repeats:(BOOL)repeats block:(void (^)(NSTimer *))block {
    NSTimer *timer = [NSTimer timerWithTimeInterval:1e9 repeats:repeats block:^(NSTimer *t) { (void)t; }];
    g_timers.push_back({ interval, [timer, repeats, block] {
        if (!repeats) [timer invalidate];
        block(timer);
    }, [timer] { return (bool)timer.valid; } });
    return timer;
}
@end

// MARK: - The screen and the window

static NSSize g_screen = { 1600, 1000 };
@interface TestScreen : NSScreen
@end
@implementation TestScreen
- (NSRect)frame { return NSMakeRect(0, 0, g_screen.width, g_screen.height); }
@end
@interface NSScreen (SeekbarControllerTests)
@end
@implementation NSScreen (SeekbarControllerTests)
+ (NSScreen *)jlt_mainScreen {
    static TestScreen *screen = [[TestScreen alloc] init];
    return screen;
}
@end
static bool g_covered = false;
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (NSWindowOcclusionState)occlusionState { return g_covered ? 0 : NSWindowOcclusionStateVisible; }
- (NSScreen *)screen { return [NSScreen jlt_mainScreen]; }
- (CGFloat)backingScaleFactor { return 2.0; }
- (NSRect)convertRectToBacking:(NSRect)r { return NSMakeRect(r.origin.x * 2, r.origin.y * 2, r.size.width * 2, r.size.height * 2); }
- (NSRect)convertRectFromBacking:(NSRect)r { return NSMakeRect(r.origin.x / 2, r.origin.y / 2, r.size.width / 2, r.size.height / 2); }
- (BOOL)isVisible { return YES; }
- (void)makeKeyAndOrderFront:(id)sender { note("  to the front: %s", self.title.UTF8String); }
@end
@interface NSApplication (SeekbarControllerTests)
@end
@implementation NSApplication (SeekbarControllerTests)
- (void)jlt_activateIgnoringOtherApps:(BOOL)flag { note("  foobar2000 comes forward"); }
@end

// MARK: - Menus

static NSInteger g_choose = -1;             // the item picked from the next menu; -1: none
@interface NSMenu (SeekbarControllerTests)
@end
@implementation NSMenu (SeekbarControllerTests)
- (BOOL)jlt_popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)at inView:(NSView *)view {
    std::string items;
    for (NSMenuItem *i in self.itemArray) {
        items += i.separatorItem ? " |" : std::string(" [") + (i.state == NSControlStateValueOn ? "x " : "") + (i.enabled ? "" : "grey ") + i.title.UTF8String + "]";
    }
    note("  menu at %g %g:%s", at.x, at.y, items.c_str());
    if (g_choose >= 0) {
        const NSInteger chosen = std::exchange(g_choose, -1);
        [self performActionForItemAtIndex:chosen];
    }
    return YES;
}
@end

// MARK: - Redraws

static int g_redraws = 0;
@interface WaveformSeekbarView (SeekbarControllerTests)
@end
@implementation WaveformSeekbarView (SeekbarControllerTests)
- (void)setNeedsDisplay:(BOOL)on {
    ++g_redraws;
    [super setNeedsDisplay:on];
}
@end

@interface WaveformSeekbarController (SeekbarControllerTests)
- (jl::wave_seekbar::SeekbarSession &)session;
@end
@implementation WaveformSeekbarController (SeekbarControllerTests)
- (jl::wave_seekbar::SeekbarSession &)session { return _host->session(); }
@end

// MARK: - foobar2000

namespace {

struct Broken {};       // not a std::exception

class Player : public playback_control {
public:
    metadb_handle_ptr track;
    bool playing = false, paused = false;
    double position = 0.0;
    int fault = 0;      // 1: a std::exception, 2: something else
    void use() const {
        if (fault == 1) throw std::runtime_error("no output");
        if (fault == 2) throw Broken{};
    }
    bool get_now_playing(metadb_handle_ptr &out) override { use(); out = track; return playing; }
    bool is_playing() override { use(); return playing; }
    bool is_paused() override { return paused; }
    void playback_seek(double time) override { use(); note("  player: seek %.3f", time); }
    double playback_get_position() override { use(); return position; }

    void start(t_track_command, bool) override {}
    void stop() override {}
    void pause(bool) override {}
    bool get_stop_after_current() override { return false; }
    void set_stop_after_current(bool) override {}
    void set_volume(float) override {}
    float get_volume() override { return 0; }
    void volume_up() override {}
    void volume_down() override {}
    void volume_mute_toggle() override {}
    void playback_seek_delta(double) override {}
    bool playback_can_seek() override { return true; }
    bool playback_format_title(titleformat_hook *, pfc::string_base &, const service_ptr_t<titleformat_object> &, titleformat_text_filter *, t_display_level) override { return false; }
};
service_impl_single_t<Player> g_player;

class Windows : public ui_control {
public:
    bool broken = false;
    bool is_visible() override { return true; }
    void activate() override {}
    void hide() override {}
    void show_preferences(const GUID &page) override {
        if (broken) throw Broken{};
        note("  preferences: %s", pfc::print_guid(page).c_str());
    }
    bool override_status_text_create(service_ptr_t<ui_status_text_override> &) override { return false; }
};
service_impl_single_t<Windows> g_windows;

std::string nameOf(const metadb_handle_ptr &track) {
    if (!track.is_valid()) return "no track";
    const std::string path = track->get_path();
    return path.substr(path.rfind('/') + 1);
}

class Grids : public jl_beatgrid {
public:
    std::map<std::string, status_t> states;
    std::vector<jl_beatgrid_notify::ptr> listeners;
    double bpm = 128.0;
    bool sections = false, gone = false;
    status_t get_status(const metadb_handle_ptr &item) override {
        const auto it = states.find(nameOf(item));
        return it == states.end() ? not_analysed : it->second;
    }
    bool get(const metadb_handle_ptr &, jl_beatgrid_summary &out, pfc::array_t<jl_beat_region> &regions, pfc::array_t<jl_bar_stat> &bars) override {
        if (gone) return false;
        out = {};
        out.bpm = bpm;
        regions.set_size(1);
        regions[0] = {};
        bars.set_size(3);
        for (size_t i = 0; i < 3; ++i) bars[i] = {};
        return true;
    }
    bool get_sections(const metadb_handle_ptr &, pfc::array_t<jl_grid_section> &out, pfc::array_t<jl_bar_stat> &bars) override {
        if (!sections) return false;
        out.set_size(2);
        for (size_t i = 0; i < 2; ++i) out[i] = {};
        bars.set_size(5);
        for (size_t i = 0; i < 5; ++i) bars[i] = {};
        return true;
    }
    void request(const metadb_handle_ptr &item, bool urgent) override { note("  grids: asked for %s%s", nameOf(item).c_str(), urgent ? ", urgent" : ""); }
    void add_notify(jl_beatgrid_notify::ptr n) override { listeners.push_back(n); }
    void remove_notify(jl_beatgrid_notify::ptr n) override { std::erase(listeners, n); }
    void tell(const metadb_handle_ptr &item) { for (const auto &l : std::vector(listeners)) l->on_ready(item); }
};
service_impl_single_t<Grids> g_grids;

class TaggedTrack : public fakehost::Track {
public:
    TaggedTrack(const char *path, double length, const char *bpm) : Track(path, 0, 1, 1), _length(length), _bpm(bpm) {}
    bool get_info_async(file_info &out) const override {
        out.set_length(_length);
        if (_bpm) out.meta_set("BPM", _bpm);
        return true;
    }

private:
    double _length;
    const char *_bpm;
};
metadb_handle_ptr newTrack(const char *path, double length, const char *bpm) { return new service_impl_t<TaggedTrack>(path, length, bpm); }

// MARK: - The waveform service

std::set<std::string> g_scanning;
std::map<std::string, WaveformData> g_cached;       // delivered inside the request

template <class T> T &unused() { alignas(T) static char room[sizeof(T)]; return *reinterpret_cast<T *>(room); }

WaveformData waveform(double seconds) {
    WaveformData d;
    d.channelCount = 1;
    d.sampleRate = 8000;
    d.duration = seconds;
    d.blockFrames = 80;
    d.hopFrames = 800;
    const auto blocks = (size_t)(seconds * 100), hops = (size_t)(seconds * 10);
    d.blockMin[0].assign(blocks, -0.5f);
    d.blockMax[0].assign(blocks, 0.5f);
    d.blockRms[0].assign(blocks, 0.25f);
    d.hopKms[0].assign(hops, 0.01f);
    d.hopMs[0].assign(hops, 0.01f);
    d.hopKmsSum.assign(hops, 0.01f);
    for (auto &band : d.hopBand) band.assign(hops, 0.01f);
    return d;
}

}  // namespace

jl::wave_seekbar::WaveformScanner::WaveformScanner() = default;
jl::wave_seekbar::WaveformScanner::~WaveformScanner() {}
WaveformService::WaveformService() : m_scanner(unused<jl::wave_seekbar::WaveformScanner>()), m_cache(unused<WaveformStore>()) {}
WaveformService::~WaveformService() {}
WaveformService &jl::wave_seekbar::getWaveformService() {
    static WaveformService service;
    return service;
}
void WaveformService::initialize() {}
void WaveformService::shutdown() {}
void WaveformService::cancelAllRequests() { note("  service: all cancelled"); }
bool WaveformService::detailEnabled() { return config::zoomDetailEnabled(config::settingsStore()); }
void WaveformService::requestWaveform(const metadb_handle_ptr &track, WaveformReadyCallback) {
    note("  service: waveform of %s", nameOf(track).c_str());
    const auto it = g_cached.find(nameOf(track));
    if (it != g_cached.end()) notifyListeners(track, &it->second);
}
void WaveformService::requestDetail(const metadb_handle_ptr &track) { note("  service: detail of %s", nameOf(track).c_str()); }
bool WaveformService::isScanning(const metadb_handle_ptr &track) { return g_scanning.contains(nameOf(track)); }
ListenerId WaveformService::addListener(WaveformListener listener) {
    m_listeners.push_back({ m_nextListenerId, std::move(listener) });
    return m_nextListenerId++;
}
void WaveformService::removeListener(ListenerId id) { std::erase_if(m_listeners, [&](const auto &l) { return l.id == id; }); }
ListenerId WaveformService::addDetailListener(DetailListener listener) {
    m_detailListeners.push_back({ m_nextListenerId, std::move(listener) });
    return m_nextListenerId++;
}
void WaveformService::removeDetailListener(ListenerId id) { std::erase_if(m_detailListeners, [&](const auto &l) { return l.id == id; }); }
static bool g_featuresWanted = false;
void WaveformService::featuresWanted(bool wanted) { g_featuresWanted = wanted; }
void WaveformService::requestFeatures(const metadb_handle_ptr &track) { note("  service: features of %s", nameOf(track).c_str()); }
ListenerId WaveformService::addFeaturesListener(FeaturesListener listener) {
    m_featuresListeners.push_back({ m_nextListenerId, std::move(listener) });
    return m_nextListenerId++;
}
void WaveformService::removeFeaturesListener(ListenerId id) { std::erase_if(m_featuresListeners, [&](const auto &l) { return l.id == id; }); }
void WaveformService::deliverFeatures(const metadb_handle_ptr &track, std::shared_ptr<const jl::wave_seekbar::TrackFeatures> features) {
    for (const auto &l : std::vector(m_featuresListeners)) l.callback(track, features);
}
void WaveformService::notifyListeners(const metadb_handle_ptr &track, const WaveformData *waveform) {
    for (const auto &l : std::vector(m_listeners)) l.callback(track, waveform);
}
void WaveformService::notifyDetail(const metadb_handle_ptr &track, std::shared_ptr<const WaveformDetail> detail) {
    for (const auto &l : std::vector(m_detailListeners)) l.callback(track, detail);
}

// Its listeners from outside, which are private
template <class Tag, auto Member> struct Reach { friend auto reach(Tag) { return Member; } };
struct ListenersTag { friend auto reach(ListenersTag); };
struct DetailListenersTag { friend auto reach(DetailListenersTag); };
struct FeaturesListenersTag { friend auto reach(FeaturesListenersTag); };
struct FeaturesTag { friend auto reach(FeaturesTag); };
struct WaveformTag { friend auto reach(WaveformTag); };
struct DetailTag { friend auto reach(DetailTag); };
template struct Reach<ListenersTag, &WaveformService::m_listeners>;
template struct Reach<DetailListenersTag, &WaveformService::m_detailListeners>;
template struct Reach<FeaturesListenersTag, &WaveformService::m_featuresListeners>;
template struct Reach<FeaturesTag, &WaveformService::deliverFeatures>;
template struct Reach<WaveformTag, &WaveformService::notifyListeners>;
template struct Reach<DetailTag, &WaveformService::notifyDetail>;

namespace jl::wave_seekbar {
void afterStart() {}
namespace beatloop {
void shutdown() {}
void setInChain(bool on) { note("  loop DSP %s the chain", on ? "in" : "out of"); }
void applyMixerBuffer(bool on, int ms) { note("  output buffer: mixer %s, %d ms", on ? "on" : "off", ms); }
}
}

namespace {

// MARK: - What is noted

void store(const char *key, int64_t value) { config::settingsStore().setInt(key, value); }
void designParamsChanged() { jl::wave_seekbar::designParamsChanged().notify({}); }
void settingsChanged() { jl::wave_seekbar::settingsChanged().notify({}); }

// What waits on the main thread
void turn() {
    for (auto now = std::exchange(g_executor->main, {}); !now.empty(); now = std::exchange(g_executor->main, {})) {
        for (const jl::Task &t : now) t();
    }
    __block bool done = false;
    dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
    while (!done) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
}

std::string lengths(NSView *view) {
    std::vector<std::string> out;
    for (NSLayoutConstraint *c in view.constraints) {
        if (c.firstItem != view || c.secondItem) continue;
        if (c.firstAttribute != NSLayoutAttributeWidth && c.firstAttribute != NSLayoutAttributeHeight) continue;
        if (![c isMemberOfClass:NSLayoutConstraint.class]) continue;
        char text[60];
        snprintf(text, sizeof text, "%s%s%g@%g", c.firstAttribute == NSLayoutAttributeWidth ? "w" : "h",
                 c.relation == NSLayoutRelationEqual ? "=" : ">=", c.constant, c.priority);
        out.push_back(text);
    }
    std::ranges::sort(out);
    std::string all;
    for (const auto &t : out) all += " " + t;
    return all;
}

void noteState(WaveformSeekbarController *c, const std::string &what) {
    for (; g_consoleRead < fakehost::consoleLines.lines.size(); ++g_consoleRead) {
        note("  console: %s", fakehost::consoleLines.lines[g_consoleRead].c_str());
    }
    WaveformSeekbarView *v = c.waveformView;
    std::string glass = "none";
    if (c.view.subviews.count > 1) {
        glass = [c.view.subviews[0] isKindOfClass:NSVisualEffectView.class] ? "below" : "above";
        glass += std::to_string(c.view.subviews.count - 1);
    }
    const auto it = config::settingsStore().getInt(config::kKeyLockedWidthShare, -1);
    note("%s: %.2f s at %.5f, tag %.2f%s%s, waveform %.1f, detail %s, grid %.2f, checks %s, watchdog %s, redraws %d, "
         "look %s, glass %s,%s, locks %lld/%lld/%lld %lld/%lld/%lld",
         what.c_str(), v.trackDuration, v.playbackPosition, v.trackBpm, v.playing ? ", playing" : "", v.analyzing ? ", analyzing" : "",
         v.waveformData ? v.waveformData->duration : 0.0, v.waveformDetail ? "yes" : "no", v.phraseGrid ? v.phraseGrid->summary.bpm : 0.0,
         timerOn(false) ? "on" : "off", timerOn(true) ? "on" : "off", std::exchange(g_redraws, 0),
         c.view.appearance ? c.view.appearance.name.UTF8String : "foobar2000's", glass.c_str(), lengths(c.view).c_str(),
         (long long)config::settingsStore().getInt(config::kKeyLockWidth, -1), (long long)config::settingsStore().getInt(config::kKeyLockedWidth, -1), (long long)it,
         (long long)config::settingsStore().getInt(config::kKeyLockHeight, -1), (long long)config::settingsStore().getInt(config::kKeyLockedHeight, -1),
         (long long)config::settingsStore().getInt(config::kKeyLockedHeightShare, -1));
}

jl::wave_seekbar::PlaybackEvents &events() { return jl::wave_seekbar::PlaybackEvents::instance(); }
WaveformService &service() { return getWaveformService(); }
void deliver(const metadb_handle_ptr &track, const WaveformData *data) { (service().*reach(WaveformTag{}))(track, data); }
void deliverDetail(const metadb_handle_ptr &track, std::shared_ptr<const WaveformDetail> detail) { (service().*reach(DetailTag{}))(track, detail); }

using FeaturesOfTrack = std::shared_ptr<const jl::wave_seekbar::TrackFeatures>;
void deliverFeatures(const metadb_handle_ptr &track, FeaturesOfTrack f) { (service().*reach(FeaturesTag{}))(track, f); }
size_t featuresListeners() { return (service().*reach(FeaturesListenersTag{})).size(); }
// The timers of that length are due
void fireAfter(double seconds) {
    const std::vector<TestTimer> now = g_timers;
    for (const TestTimer &t : now) if (t.interval == seconds && t.on()) t.fire();
}

// Everything as at the start
void fresh(const char *title) {
    turn();
    note("== %s", title);
    fakehost::store.values.clear();
    g_player.track.release();
    g_player.playing = g_player.paused = false;
    g_player.position = 0;
    g_player.fault = 0;
    g_windows.broken = false;
    g_grids.states.clear();
    g_grids.sections = g_grids.gone = false;
    g_grids.bpm = 128.0;
    g_scanning.clear();
    g_cached.clear();
    g_screen = { 1600, 1000 };
    g_redraws = 0;
    std::erase_if(g_timers, [](const TestTimer &t) { return !t.on(); });
}

struct Panel {
    WaveformSeekbarController *c;
    TestWindow *window;
    explicit Panel(NSDictionary *parameters = nil, NSSize size = { 500, 90 }) {
        c = [[WaveformSeekbarController alloc] initWithParameters:parameters];
        (void)c.view;
        c.view.frame = NSMakeRect(0, 0, size.width, size.height);
        noteState(c, "loaded");
    }
    // AppKit says that it appeared
    void open() {
        window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 300) styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        [window.contentView addSubview:c.view];
        g_redraws = 0;
    }
    void close() {
        [c.view removeFromSuperview];
        window = nil;
    }
    void step(const std::string &what) { turn(); noteState(c, what); }
    // Hiding it stops the checks; a pause starts them again
    void restart() {
        events().pause(true);
        events().pause(false);
        turn();
        g_redraws = 0;
    }
    void check(const std::string &what) { fire(false); step(what); }
    void menu(NSInteger choose) {
        g_choose = choose;
        [c waveformSeekbarViewRequestsContextMenu:c.waveformView atPoint:NSMakePoint(20, 30)];
        step("menu, item " + std::to_string(choose));
    }
};

// MARK: - Scenarios

const char *kOne = "file:///Example/One.flac", *kTwo = "file:///Example/Two.flac";

void tracks() {
    fresh("tracks and waveforms");
    const auto one = newTrack(kOne, 60.0, "128"), two = newTrack(kTwo, 90.5, nullptr);
    const WaveformData a = waveform(60.0), b = waveform(90.5);
    @autoreleasepool {
        Panel p;
        p.open();
        p.step("appeared, nothing plays");
        events().newTrack(one);
        note("before the main thread's turn: %s", timerOn(false) ? "checks" : "no checks");
        p.step("new track");
        deliver(two, &b);
        p.step("another track's waveform");
        deliver(nullptr, &a);
        p.step("no track's waveform");
        deliver(one, &a);
        p.step("its waveform");
        CHECK(p.c.waveformView.waveformData != &a, "the controller keeps its own copy");
        events().seek(15.0);
        p.step("seek to 15 s");
        [p.c session].playbackTime(30.0);
        p.step("time 30 s");
        events().newTrack(two);
        p.step("the next track");
        deliver(two, nullptr);
        p.step("the scan failed");
        const WaveformData empty;
        deliver(two, &b);
        p.step("came after all");
        deliver(two, &empty);
        p.step("an empty one");
        events().newTrack(nullptr);
        p.step("no track");
        events().seek(3.0);
        p.step("seek without a length");
        events().newTrack(fakehost::track(kOne, 0, 1, 1));
        p.step("a track without info");
        events().stop(false);
        p.step("stop");
        deliver(one, &a);
        p.step("late, after the stop");
        g_cached["One.flac"] = a;
        events().newTrack(one);
        p.step("a cached one");
        events().stop(false);
        p.step("stop");
    }

    fresh("fine detail");
    store(config::kKeyZoomDetail, 1);
    const auto detail = std::make_shared<const WaveformDetail>();
    @autoreleasepool {
        Panel p;
        p.open();
        events().newTrack(one);
        p.step("new track");
        deliverDetail(two, detail);
        p.step("another track's detail");
        deliverDetail(one, nullptr);
        p.step("none");
        deliver(one, &a);
        p.step("its waveform");
        deliverDetail(one, detail);
        p.step("its detail");
        deliver(one, &a);
        p.step("the waveform again");
        store(config::kKeyZoomDetail, 0);
        settingsChanged();
        p.step("switched off");
        deliverDetail(one, detail);
        p.step("comes when it is off");
        store(config::kKeyZoomDetail, 1);
        settingsChanged();
        p.step("on again");
        store(config::kKeyZoomEnabled, 0);
        settingsChanged();
        p.step("without zoom");
        store(config::kKeyZoomEnabled, 1);
        events().newTrack(two);
        p.step("the next track");
        settingsChanged();
        p.step("settings without a waveform");
        deliverDetail(two, detail);
        deliver(two, &b);
        p.step("the detail first");
        events().stop(false);
        p.step("stop");
    }
}

void grids() {
    fresh("beat grids");
    const auto one = newTrack(kOne, 60.0, "128"), two = newTrack(kTwo, 90.5, nullptr);
    const WaveformData a = waveform(60.0), b = waveform(90.5);
    @autoreleasepool {
        Panel p;
        p.open();
        events().newTrack(one);
        deliver(one, &a);
        turn();
        deliver(one, &a);
        p.step("a waveform, no grid wanted");
        store(config::kKeyPhraseMarkers, 1);
        settingsChanged();
        p.step("wanted: not analysed");
        g_grids.states["One.flac"] = jl_beatgrid::queued;
        settingsChanged();
        p.step("queued");
        g_grids.states["One.flac"] = jl_beatgrid::analysing;
        settingsChanged();
        p.step("analysing");
        g_grids.states["One.flac"] = jl_beatgrid::ready;
        g_grids.tell(two);
        p.step("another track's is ready");
        g_grids.tell(nullptr);
        p.step("no track's");
        g_grids.tell(one);
        p.step("ready");
        for (const double bpm : { 127.996, 128.005, 99.995, 174.125, 0.5, 1234.5678 }) {
            g_grids.bpm = bpm;
            g_grids.tell(one);
            p.step("analysed again");
        }
        g_grids.sections = true;
        g_grids.tell(one);
        p.step("with sections");
        settingsChanged();
        p.step("settings change with a grid");
        store(config::kKeyPhraseMarkers, 0);
        settingsChanged();
        p.step("not wanted any more");
        g_grids.tell(one);
        p.step("ready, not wanted");
        store(config::kKeyControlsMode, config::ControlsMixer);
        store(config::kKeyMixerOutputBufferMs, 150);
        settingsChanged();
        p.step("the mixer wants it");
        store(config::kKeyControlsMode, config::ControlsNone);
        store(config::kKeyBpmSync, 1);
        store(config::kKeyCursorEffect, config::CursorEffectGlow);
        settingsChanged();
        p.step("so does a synced effect");
        events().newTrack(two);
        p.step("the next track");
        g_grids.states["Two.flac"] = jl_beatgrid::ready;
        g_grids.tell(two);
        p.step("its grid before its waveform");
        g_grids.states["Two.flac"] = jl_beatgrid::unavailable;
        deliver(two, &b);
        p.step("none there");
        g_grids.states["Two.flac"] = jl_beatgrid::ready;
        g_grids.gone = true;
        g_grids.tell(two);
        p.step("ready, but not given");
        g_grids.gone = false;
        g_grids.tell(two);
        p.step("given");
        events().stop(false);
        p.step("stop");
        g_grids.tell(two);
        p.step("ready after the stop");
    }
    note("grid listeners left: %zu", g_grids.listeners.size());

    fresh("without BPM Analyzer");
    const auto services = fakehost::services;
    std::erase_if(fakehost::services, [](const auto &s) { return s.first == jl_beatgrid::class_guid; });
    store(config::kKeyPhraseMarkers, 1);
    @autoreleasepool {
        Panel p;
        events().newTrack(one);
        turn();
        deliver(one, &a);
        p.step("wanted, but not installed");
    }
    fakehost::services = services;
}

void positions() {
    fresh("position checks");
    const auto one = newTrack(kOne, 60.0, "128");
    const WaveformData a = waveform(60.0);
    g_player.track = one;
    g_player.playing = true;
    @autoreleasepool {
        g_player.position = 12.0;
        Panel p;
        p.open();
        p.step("appeared while playing");
        deliver(one, &a);
        p.step("its waveform");
        g_player.position = 12.001;
        p.check("a check, too little moved");
        g_player.position = 13.0;
        p.check("a check");
        store(config::kKeyCursorTime, 1);
        settingsChanged();
        g_player.position = 14.0;
        p.check("the next second");
        p.c.view.hidden = YES;
        p.step("hidden: the checks stop");
        p.restart();
        g_player.position = 15.0;
        p.check("hidden");
        p.c.view.hidden = NO;
        p.window.contentView.hidden = YES;
        p.restart();
        g_player.position = 16.0;
        p.check("its parent hidden");
        p.window.contentView.hidden = NO;
        p.restart();
        p.check("shown again");
        p.c.view.frame = NSMakeRect(10.3, 5.2, 400.4, 80.7);
        g_player.position = 16.0001;
        fire(false);
        const NSRect f = p.c.waveformView.frame;
        note("the picture at %.3f %.3f %.3f %.3f", f.origin.x, f.origin.y, f.size.width, f.size.height);
        p.c.view.frame = NSMakeRect(20, 10, 300, 60);
        [p.c viewDidLayout];
        note("after layout at %g %g %g %g", p.c.waveformView.frame.origin.x, p.c.waveformView.frame.origin.y,
             p.c.waveformView.frame.size.width, p.c.waveformView.frame.size.height);
        g_player.position = 17.0;
        p.close();
        p.step("taken out of the window");
        p.restart();
        p.check("without a window");
        p.open();
        p.restart();
        g_player.paused = true;
        p.check("paused, not said yet");
        events().pause(true);
        p.step("paused");
        events().pause(false);
        g_player.paused = false;
        p.step("goes on");
        p.check("a check");
        for (const int fault : { 1, 2 }) {
            g_player.fault = fault;
            g_player.position = 20.0 + fault;
            p.check("the player fails");
        }
        g_player.fault = 0;
        g_player.playing = false;
        p.check("not playing");
        g_player.playing = true;
        [p.c viewWillDisappear];
        p.step("disappears");
        [p.c viewWillDisappear];
        p.step("once more");
        [p.c viewDidAppear];
        p.step("and is back: no checks");
        events().pause(true);
        p.step("paused");
        events().pause(false);
        p.step("goes on: checks");
        events().stop(false);
        p.step("stop");
        p.check("nothing to check");
    }

    fresh("joining");
    g_player.track = one;
    g_player.playing = true;
    @autoreleasepool {
        g_player.paused = true;
        g_player.position = 6.0;
        Panel p;
        g_player.position = 7.0;
        g_player.paused = false;
        p.check("paused when it came: the checks run idle");
        events().pause(false);
        p.check("goes on");
    }
    @autoreleasepool {
        g_player.fault = 1;
        Panel p;
        p.open();
        p.step("the player fails at first");
        g_player.fault = 0;
        [p.c viewDidAppear];
        p.step("appears again");
        [p.c viewDidAppear];
        p.step("and again, still without a waveform");
        deliver(one, &a);
        [p.c viewDidAppear];
        p.step("with one");
    }
    @autoreleasepool {
        g_player.track = fakehost::track(kTwo, 0, 1, 1);
        Panel p;
        g_player.track.release();
        Panel q;
    }
}

void watchdog() {
    fresh("the watchdog");
    const auto one = newTrack(kOne, 60.0, "128"), two = newTrack(kTwo, 90.5, nullptr);
    const WaveformData a = waveform(60.0);
    @autoreleasepool {
        Panel p;
        events().newTrack(one);
        p.step("new track");
        const auto due = std::ranges::find_if(g_timers, [](const TestTimer &t) { return isWatchdog(t) && t.on(); });
        note("the watchdog waits %g s", due->interval);
        g_scanning.insert("One.flac");
        for (int i = 0; i < 3; ++i) {
            fire(true);
            p.step("time is up, the scan runs");
        }
        g_scanning.clear();
        fire(true);
        p.step("time is up: asks again");
        fire(true);
        p.step("time is up: gives up");
        deliver(one, &a);
        p.step("late");
        events().newTrack(two);
        p.step("the next track");
        fire(true);
        p.step("has its own retry");
        events().stop(false);
        p.step("stop");
        events().newTrack(nullptr);
        p.step("no track has none");
        events().newTrack(one);
        turn();
        events().stop(false);
        turn();
        [p.c viewDidAppear];
        p.step("appears after a stop");
    }
}

void settings() {
    fresh("the settings");
    @autoreleasepool {
        store(config::kKeyGlassBackground, 1);
        store(config::kKeyColorMode, config::ColorModeDark);
        store(config::kKeyControlsMode, config::ControlsMixer);
        Panel p;
        for (const int64_t mode : { 1, 0, 2, 7, 1, -1 }) {
            store(config::kKeyColorMode, mode);
            settingsChanged();
            p.step("colour mode " + std::to_string(mode));
        }
        settingsChanged();
        p.step("nothing new");
        store(config::kKeyGlassBackground, 0);
        settingsChanged();
        p.step("no glass");
        store(config::kKeyGlassBackground, 1);
        store(config::kKeyMixerOutputBufferMs, 4294967396);
        settingsChanged();
        p.step("glass, a buffer beyond 32 bits");
    }
}

void locks() {
    fresh("locked sizes");
    @autoreleasepool {
        Panel p;
        p.open();
        p.menu(0);
        p.menu(1);
        p.menu(-1);
        g_screen = { 800, 2000 };
        [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidChangeScreenParametersNotification object:NSApp];
        p.step("another resolution");
        g_screen = { 3200, 1000 };
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeScreenNotification object:p.window];
        p.step("another display");
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeScreenNotification object:nil];
        g_screen = { 1600, 1000 };
        TestWindow *before = p.window;
        p.close();
        p.open();
        p.step("in another window");
        g_screen = { 1000, 1000 };
        [[NSNotificationCenter defaultCenter] postNotificationName:NSWindowDidChangeScreenNotification object:before];
        p.step("the old window's display");
        store(config::kKeyLockRelative, 0);
        settingsChanged();
        p.step("no longer following");
        p.menu(0);
        p.c.view.frame = NSMakeRect(0, 0, 333.7, 61.3);
        p.menu(0);
        store(config::kKeyLockRelative, 1);
        settingsChanged();
        p.step("following again");
        p.menu(1);
        g_screen = { 0, 0 };
        p.menu(1);
        settingsChanged();
        p.step("without a screen");
    }
    fresh("locks stored before");
    store(config::kKeyLockWidth, 1);
    store(config::kKeyLockedWidth, 640);
    store(config::kKeyLockHeight, 1);
    store(config::kKeyLockedHeight, 39);
    @autoreleasepool { Panel p; p.menu(-1); }
    store(config::kKeyLockedHeight, 60);
    store(config::kKeyLockedHeightShare, 100);
    @autoreleasepool { Panel p; p.menu(-1); }
    store(config::kKeyColorMode, config::ColorModeDark);
    store(config::kKeyGlassBackground, 1);
    for (NSString *slot in @[ @"bar", @"top", @"pane" ]) {
        note("in the shell: %s", slot.UTF8String);
        @autoreleasepool {
            Panel p(@{ @"jl_host" : @"shell", @"jl_slot" : slot });
            note("corner %g, clips %d", p.c.view.layer.cornerRadius, p.c.view.layer.masksToBounds);
            p.menu(-1);
            settingsChanged();
            p.step("settings changed");
            p.open();
            p.step("appeared");
        }
    }
    @autoreleasepool {
        Panel p(@{ @"jl_host" : @"other", @"jl_slot" : @"bar" });
        note("corner %g, clips %d", p.c.view.layer.cornerRadius, p.c.view.layer.masksToBounds);
    }
}

void requests() {
    fresh("what is asked of foobar2000");
    const auto one = newTrack(kOne, 60.0, "128");
    const WaveformData a = waveform(60.0);
    g_player.track = one;
    g_player.playing = true;
    g_player.position = 6.0;
    @autoreleasepool {
        Panel p;
        WaveformSeekbarView *v = p.c.waveformView;
        [v accessibilityPerformIncrement];
        p.step("a step forward");
        for (const int fault : { 1, 2 }) {
            g_player.fault = fault;
            [v accessibilityPerformDecrement];
            p.step("the player fails");
        }
        note("position asked: %g", [p.c waveformSeekbarViewPlaybackTime:v]);
        g_player.fault = 0;
        note("position asked: %g", [p.c waveformSeekbarViewPlaybackTime:v]);
        g_player.playing = false;
        note("position asked: %g", [p.c waveformSeekbarViewPlaybackTime:v]);

        TestWindow *preferences = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskBorderless
                                                                 backing:NSBackingStoreBuffered defer:YES];
        preferences.releasedWhenClosed = NO;
        preferences.title = @"foobar2000 preferences";
        p.menu(3);
        g_windows.broken = true;
        p.menu(3);
        [preferences close];
    }
    @autoreleasepool {
        Panel p(@{ @"jl_host" : @"shell" });
        p.menu(0);
    }
}

void lifetime() {
    fresh("the end");
    const auto one = newTrack(kOne, 60.0, "128");
    __weak WaveformSeekbarController *gone = nil;
    g_deckLetGo = [] { note("  loop DSP: let go"); };
    @autoreleasepool {
        Panel p, q;
        gone = p.c;
        events().newTrack(one);
        turn();
        noteState(p.c, "first");
        noteState(q.c, "second");
        note("listeners: %zu waveform, %zu detail, %zu grid", (service().*reach(ListenersTag{})).size(),
             (service().*reach(DetailListenersTag{})).size(), g_grids.listeners.size());
        p.c = nil;
    }
    note("%s; listeners: %zu waveform, %zu detail, %zu grid; checks %s, watchdog %s", gone ? "still there" : "gone",
         (service().*reach(ListenersTag{})).size(), (service().*reach(DetailListenersTag{})).size(), g_grids.listeners.size(),
         timerOn(false) ? "on" : "off", timerOn(true) ? "on" : "off");
    g_deckLetGo = nullptr;
    events().seek(1.0);
    settingsChanged();
    turn();
}

// foobar2000's objects go before exit(), the panels may stay.
void quit() {
    fresh("the quit");
    TEST_CASE("the quit");
    const auto one = newTrack(kOne, 60.0, "128");
    @autoreleasepool {
        Panel p;
        events().newTrack(one);
        turn();
        CHECK(g_grids.listeners.size() == 1, "listens for grids");
        const auto held = one->service_add_ref();
        one->service_release();
        events().quit();
        CHECK(g_grids.listeners.empty(), "no longer");
        const auto left = one->service_add_ref();
        one->service_release();
        CHECK(left < held, "nor holds the track");
        settingsChanged();
        turn();
        events().newTrack(one);
        turn();
        const auto later = one->service_add_ref();
        one->service_release();
        CHECK(later == left, "nor one that starts later");
    }
}

// A panel may be let go of only while exit() runs. Registered before the list's first use, so it runs after what exit()
// destroys of it; a destroyed mutex throws.
void letGoAtExit() {
    try {
        events().remove(nullptr);
    } catch (const std::exception &e) {
        printf("FAIL the seekbars' list is gone at exit: %s\n", e.what());
        fflush(stdout);
        _Exit(1);
    }
}

#include "DesignScenario.h"

void swap(Class type, SEL a, SEL b) {
    method_exchangeImplementations(class_getInstanceMethod(type, a), class_getInstanceMethod(type, b));
}

}  // namespace

int main() {
    atexit(letGoAtExit);
    @autoreleasepool {
        [NSApplication sharedApplication];
        swap(object_getClass(NSTimer.class), @selector(scheduledTimerWithTimeInterval:repeats:block:), @selector(jlt_scheduledTimerWithTimeInterval:repeats:block:));
        method_setImplementation(class_getClassMethod(NSScreen.class, @selector(mainScreen)),
                                 class_getMethodImplementation(object_getClass(NSScreen.class), @selector(jlt_mainScreen)));
        swap(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), @selector(jlt_popUpMenuPositioningItem:atLocation:inView:));
        swap(NSApplication.class, @selector(activateIgnoringOtherApps:), @selector(jlt_activateIgnoringOtherApps:));
        fakeservices::clock = std::make_shared<StandingClock>();
        fakeservices::executor = g_executor;
        fakehost::start();
        fakehost::services.emplace_back(playback_control::class_guid, &g_player);
        fakehost::services.emplace_back(ui_control::class_guid, &g_windows);
        fakehost::services.emplace_back(jl_beatgrid::class_guid, &g_grids);
        tracks();
        grids();
        positions();
        watchdog();
        settings();
        locks();
        requests();
        lifetime();
        referencelines::compare("controller.txt", g_log);
        quit();
        g_log.clear();
        fakedesigns::note = [](const std::string &line) { g_log += line + "\n"; };
        designs();
        referencelines::compare("designs.txt", g_log);
    }
    return testsupport::summarize("SeekbarControllerTests");
}
