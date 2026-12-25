//
//  SeekbarSessionTests.cpp
//  foo_wave_seekbar_mac
//
//  One seekbar's life without a platform and without foobar2000: tracks and
//  the waveforms, details and grids that belong to them, the position checks,
//  the watchdog, locked sizes, the look and the context menu. The same in
//  foobar2000's terms is in the Mac's SeekbarControllerTests.
//

#include "SceneFakes.h"
#include "wave_seekbar/SeekbarSession.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;
using namespace scenefakes;

namespace {

using Said = std::vector<std::string>;

struct FakeSource final : SessionSource {
    Said said;
    bool track = false, scans = false, broken = false, gives = true;
    GridState grid = GridState::None;
    std::optional<double> position;
    std::function<void()> whenJoined = [] {}, whenAsked = [] {};

    void join() override { said.push_back("join"); whenJoined(); }
    bool hasTrack() override { return track; }
    void requestWaveform() override { said.push_back("waveform"); whenAsked(); }
    void requestDetail() override { said.push_back("detail"); }
    bool scanning() override { return scans; }
    GridState gridState() override { return grid; }
    bool readGrid(PhraseGrid &out) override {
        out.summary.bpm = 128.005;
        out.bars.assign(3, {});
        return gives;
    }
    void requestGrid() override { said.push_back("grid"); }
    std::optional<double> playingAt() override {
        if (broken) throw 1;
        return position;
    }
    void setMixerAudio(bool on, int ms) override { said.push_back((on ? "mixer " : "no mixer ") + std::to_string(ms)); }
    void showPreferences() override { said.push_back("preferences"); }
};

// A loop DSP that takes nothing it is sent, and notes it
struct Deck final : MixerDeck {
    bool runs = false;
    int letGo = 0;
    std::vector<LoopAction::Kind> actions;
    std::vector<double> armed;
    bool running() override { return runs; }
    uint64_t armSeek(double target, const LoopAction *, double) override { armed.push_back(target); return armed.size(); }
    uint64_t act(const LoopAction &action) override { actions.push_back(action.kind); return actions.size(); }
    void sync(uint64_t, double) override {}
    LoopStatus status() override { return {}; }
    double playedSinceSeek() override { return NAN; }
    void releaseClock() override {}
    void setLowLatency(const void *, bool) override {}
    void setReserve(const void *, double, double) override {}
    void clearReserve(const void *) override { ++letGo; }
    int outputBufferMs() override { return 100; }
};

struct FakeWindow final : SessionWindow {
    int redraws = 0, starts = 0, snaps = 0, raised = 0;
    bool checks = false, sight = true, blur = false;
    Size size{ 500, 90 }, screen{ 1600, 1000 };
    double heldWidth = 0, heldHeight = 0;
    ColorMode mode = ColorModeSystem;

    void redraw() override { ++redraws; }
    double length(Side side) override { return side == Side::Width ? size.w : size.h; }
    double screenLength(Side side) override { return side == Side::Width ? screen.w : screen.h; }
    void holdLength(Side side, double points) override { (side == Side::Width ? heldWidth : heldHeight) = points; }
    void freeLength(Side side) override { holdLength(side, 0); }
    void pinAppearance(ColorMode to) override { mode = to; }
    void showBlur(bool on) override { blur = on; }
    bool inSight() override { return sight; }
    void keepOnPixels() override { ++snaps; }
    void startChecks() override { checks = true; ++starts; }
    void stopChecks() override { checks = false; }
    void raisePreferences() override { ++raised; }
};

struct Stage {
    const WaveformData data = track();
    FakeHost view;
    FakePainter painter;
    Deck deck;
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    Services services;
    std::unique_ptr<SeekbarScene> scene;
    FakeSource source;
    FakeWindow window;
    std::unique_ptr<SeekbarSession> session;

    explicit Stage(const std::vector<std::pair<const char *, int>> &stored = {}, HostSlot slot = HostSlot::Classic) {
        services.clock = clock;
        services.executor = executor;
        services.settings = makeMemorySettings();
        services.text = std::make_shared<FixedTextMeasurer>(6, 12);
        services.log = log;
        for (const auto &[key, value] : stored) set(key, value);
        scene = std::make_unique<SeekbarScene>(view, painter, deck, services);
        session = std::make_unique<SeekbarSession>(*scene, source, window, slot, services);
        session->applyLook();
        session->begin();
    }
    void set(const char *key, int value) { services.settings->setInt(key, value); }
    int stored(const char *key) { return static_cast<int>(services.settings->getInt(key, -1)); }
    void change(const char *key, int value) {
        set(key, value);
        session->settingsChanged();
    }
    void play() {
        source.track = true;
        session->newTrack(60.0, 128.0);
    }
    // The mixer's beat loop, from where the cursor is
    void loopAt(double seconds) {
        source.grid = GridState::Ready;
        play();
        session->waveform(&data);
        session->seeked(seconds);
        scene->mixer().toggleLoop();
    }
    Said said() { return std::exchange(source.said, {}); }
    Said lines() { return std::exchange(log->lines, {}); }
};

void testTrack() {
    TEST_CASE("a track");
    Stage s;
    CHECK(s.said() == Said{ "no mixer 100" }, "the mixer's sound first");
    s.play();
    CHECK(s.said() == Said{ "waveform" } && s.scene->analyzing() && s.scene->isPlaying() && s.window.checks, "asks for its waveform");
    CHECK(s.scene->trackDuration() == 60.0 && s.scene->tagBpm() == 128.0 && s.scene->position() == 0.0, "its length and tempo");
    s.session->waveform(&s.data);
    CHECK(s.scene->waveform() && s.scene->waveform() != &s.data && !s.scene->analyzing(), "a copy of its own");
    CHECK(s.said().empty(), "no detail and no grid unless they are wanted");
    s.session->seeked(15.0);
    CHECK(s.scene->position() == 0.25, "a seek");
    s.deck.letGo = 0;
    s.session->paused(true);
    CHECK(!s.window.checks && !s.scene->isPlaying() && s.deck.letGo == 1, "paused: the loop DSP needn't read ahead");
    s.session->paused(false);
    CHECK(s.window.checks && s.scene->isPlaying(), "goes on");
    s.session->waveform(nullptr);
    CHECK(!s.scene->waveform(), "the scan failed");
    s.source.track = false;
    s.session->stopped();
    CHECK(!s.window.checks && s.scene->trackDuration() == 0.0 && !s.scene->isPlaying(), "stopped");
    s.session->newTrack(0, 0);
    CHECK(s.said().empty() && s.window.checks, "no track: nothing to ask for");
    s.session->seeked(3.0);
    CHECK(s.scene->position() == 0.0, "nothing to seek in");
}

void testEnd() {
    TEST_CASE("the end");
    Stage s({ { kKeyPhraseMarkers, 1 } });
    s.source.grid = GridState::Ready;
    s.play();
    s.session->waveform(&s.data);
    CHECK(s.scene->waveform() && s.scene->phraseGrid(), "both shown");
    s.session.reset();
    CHECK(!s.scene->waveform() && !s.scene->phraseGrid() && !s.window.checks, "the scene doesn't keep what is gone");
    s.executor->advance(std::chrono::minutes(1));
    CHECK(s.lines().size() == 1, "nor does the watchdog bark");
}

// The loop is the DSP's: a layout change or a closed panel doesn't stop it
void testEndInALoop() {
    TEST_CASE("the end while a beat loop plays");
    Stage s({ { kKeyControlsMode, ControlsMixer } });
    s.deck.runs = true;
    s.loopAt(20.0);
    CHECK(s.scene->mixer().loop().active() && s.deck.armed.size() == 1, "given to the DSP");
    s.session.reset();
    CHECK(s.deck.actions.empty() && s.deck.armed.size() == 1, "nothing more is asked of it");
    CHECK(!s.scene->waveform() && !s.scene->phraseGrid() && s.scene->mixer().loop().active(), "only the data goes");
    s.scene.reset();
    CHECK(s.deck.actions.empty(), "nor when the seekbar goes");

    Stage next({ { kKeyControlsMode, ControlsMixer } });
    next.deck.runs = true;
    next.loopAt(20.0);
    next.play();
    CHECK(next.deck.actions == std::vector{ LoopAction::Exit }, "another track ends it");
}

void testDetail() {
    TEST_CASE("fine detail");
    Stage s({ { kKeyZoomDetail, 1 } });
    const auto detail = std::make_shared<const WaveformDetail>();
    s.play();
    s.session->detail(nullptr);
    CHECK(!s.scene->detail(), "none");
    s.said();
    s.session->waveform(&s.data);
    CHECK(s.said() == Said{ "detail" }, "asked for once the waveform is there");
    s.session->detail(detail);
    s.session->waveform(&s.data);
    CHECK(s.scene->detail() == detail.get() && s.said().empty(), "once");
    s.change(kKeyZoomDetail, 0);
    CHECK(!s.scene->detail(), "switched off");
    s.session->detail(detail);
    CHECK(!s.scene->detail(), "too late");
    s.said();
    s.change(kKeyZoomDetail, 1);
    CHECK(s.said() == (Said{ "no mixer 100", "detail" }), "on again");
    s.session->detail(detail);
    s.play();
    CHECK(!s.scene->detail(), "not for the next track");
}

void testGrid() {
    TEST_CASE("beat grid");
    Stage s({ { kKeyPhraseMarkers, 1 } });
    s.play();
    s.source.grid = GridState::NotAnalysed;
    s.session->gridReady();
    CHECK(s.lines().empty(), "not before the waveform");
    s.said();
    s.session->waveform(&s.data);
    CHECK(s.said() == Said{ "grid" } && s.lines() == Said{ "Beat grid: asked BPM Analyzer for this track" }, "asked for");
    s.source.grid = GridState::Coming;
    s.session->settingsChanged();
    s.source.grid = GridState::None;
    s.session->settingsChanged();
    CHECK(s.lines().empty() && !s.scene->phraseGrid(), "on its way, or nobody to make one");
    s.source.grid = GridState::Unavailable;
    s.session->gridReady();
    CHECK(s.lines() == Said{ "Beat grid: none for this track (no steady beat, or analysis failed)" }, "none");
    s.source.grid = GridState::Ready;
    s.source.gives = false;
    s.session->gridReady();
    CHECK(!s.scene->phraseGrid() && s.lines().empty(), "not given after all");
    s.source.gives = true;
    s.session->gridReady();
    CHECK(s.scene->phraseGrid() && s.lines() == Said{ "Beat grid: 128.01 BPM, 3 bars, 1 grid(s)" }, "there");
    s.session->settingsChanged();
    s.session->waveform(&s.data);
    CHECK(s.lines().empty(), "and not read again");
    s.change(kKeyPhraseMarkers, 0);
    CHECK(!s.scene->phraseGrid(), "not wanted");
    s.change(kKeyControlsMode, ControlsMixer);
    CHECK(s.scene->phraseGrid(), "the mixer wants it");
}

void testChecks() {
    TEST_CASE("position checks");
    Stage s;
    s.play();
    s.session->waveform(&s.data);
    s.source.position = 30.0;
    s.window.redraws = 0;
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.5 && s.window.redraws == 1 && s.window.snaps == 1, "moves on");
    s.session->checkPosition();
    CHECK(s.window.redraws == 1, "drawn only when it looks different");
    s.window.sight = false;
    s.source.position = 45.0;
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.5 && s.window.snaps == 2, "out of sight");
    s.window.sight = true;
    s.source.broken = true;
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.5, "the player fails");
    s.source.broken = false;
    s.source.position.reset();
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.5, "not playing");
    s.source.position = 45.0;
    s.session->paused(true);
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.5, "paused");
    s.session->paused(false);
    s.session->checkPosition();
    CHECK(s.scene->position() == 0.75, "goes on");
    s.session->disappeared();
    CHECK(!s.window.checks, "hidden");
}

void testLoopChecks() {
    TEST_CASE("position checks and a beat loop");
    for (const bool sight : { true, false }) {
        Stage s({ { kKeyControlsMode, ControlsMixer } });
        s.loopAt(20.0);
        const BeatLoop loop = s.scene->mixer().loop();
        CHECK(loop.active() && s.view.seeks == std::vector{ loop.start }, "plays from its start");
        s.clock->advance(std::chrono::seconds(2));
        s.window.sight = sight;
        s.source.position = loop.end - 1.0;
        s.session->checkPosition();
        CHECK(s.view.seeks.size() == 1, "inside");
        s.source.position = loop.end + 0.01;
        s.session->checkPosition();
        CHECK(s.view.seeks.size() == 2 && s.view.seeks.back() < loop.start + 0.1, sight ? "back at its end" : "out of sight too");
    }

    // Until the DSP has taken a seek of ours, the cursor shows where it will play from
    Stage s({ { kKeyControlsMode, ControlsMixer } });
    s.deck.runs = true;
    s.loopAt(20.0);
    const double from = s.scene->mixer().loop().start / 60.0;
    CHECK(s.deck.armed.size() == 1 && s.deck.armed[0] < from * 60.0 && s.scene->position() == from, "a seek that starts early");
    s.session->seeked(s.deck.armed[0]);
    CHECK(s.scene->position() == from, "foobar2000 tells of it");
    s.scene->setPosition(0.0);
    s.session->playbackTime(45.0);
    CHECK(s.scene->position() == from, "the time");
    s.scene->setPosition(0.0);
    s.source.position = 45.0;
    s.session->checkPosition();
    CHECK(s.scene->position() == from, "a check");
}

void testJoining() {
    TEST_CASE("joining");
    Stage s;
    s.source.whenJoined = [&] {
        s.play();
        s.session->playbackTime(15.0);
        s.session->joined(true);
    };
    s.said();
    s.session->appeared();
    CHECK(s.said() == (Said{ "join", "waveform" }) && s.scene->position() == 0.25, "what plays already");
    // It joined while paused: shown as playing, with checks that do nothing
    s.source.position = 30.0;
    s.session->checkPosition();
    CHECK(s.scene->isPlaying() && s.window.checks && s.scene->position() == 0.25, "paused");
    s.session->appeared();
    CHECK(s.said() == Said{ "waveform" }, "asks again while it has none");
    s.session->waveform(&s.data);
    s.session->appeared();
    CHECK(s.said().empty(), "but not with one");
}

void testWatchdog() {
    TEST_CASE("the watchdog");
    Stage s;
    s.play();
    s.said();
    s.executor->advance(std::chrono::milliseconds(29999));
    CHECK(s.said().empty() && s.lines().empty(), "not yet");
    s.source.scans = true;
    s.executor->advance(std::chrono::milliseconds(1));
    s.executor->advance(std::chrono::minutes(10));
    CHECK(s.said().empty() && s.scene->analyzing(), "a scan that runs is waited for");
    s.source.scans = false;
    s.executor->advance(std::chrono::seconds(30));
    CHECK(s.said() == Said{ "waveform" } && s.lines() == Said{ "Analysis timed out, re-requesting waveform" }, "asked again, once");
    s.executor->advance(std::chrono::seconds(30));
    CHECK(s.said().empty() && s.lines() == Said{ "Analysis timed out, giving up on this track" } && !s.scene->analyzing(), "then given up");
    s.executor->advance(std::chrono::minutes(10));
    CHECK(s.lines().empty(), "for good");
    s.play();
    s.executor->advance(std::chrono::seconds(30));
    CHECK(s.said() == (Said{ "waveform", "waveform" }) && s.lines().size() == 1, "the next track is asked for again too");
    s.play();
    s.session->waveform(&s.data);
    s.executor->advance(std::chrono::minutes(1));
    CHECK(s.lines().empty(), "not when it came");
    s.play();
    s.session->stopped();
    s.executor->advance(std::chrono::minutes(1));
    CHECK(s.lines().empty(), "nor after a stop");

    // A stored waveform comes inside the request, before the watchdog starts
    Stage at;
    at.source.whenAsked = [&] { at.session->waveform(&at.data); };
    at.said();
    at.play();
    at.executor->advance(std::chrono::seconds(61));
    CHECK(at.scene->waveform() && at.said() == Said{ "waveform" } && at.lines().empty(), "nor when it came at once");
}

void testLocks() {
    TEST_CASE("locked sizes");
    Stage s;
    const auto titles = [&] {
        std::string out;
        for (const MenuItem &i : s.session->contextMenu()) out += i.kind == MenuItem::Kind::Separator ? "|" : (i.checked ? "x" : "") + i.title + ",";
        return out;
    };
    CHECK(titles() == "Lock Width,Lock Height,|Preferences...,", titles().c_str());
    CHECK(s.lines().front() == "Context menu requested", "the console says so");
    s.session->chosen(s.session->contextMenu()[0].id);
    CHECK(s.window.heldWidth == 500 && s.window.heldHeight == 0, "the width it has");
    CHECK(s.stored(kKeyLockWidth) == 1 && s.stored(kKeyLockedWidth) == 500 && s.stored(kKeyLockedWidthShare) == 312500, "stored, with its share");
    CHECK(titles() == "xLock Width,Lock Height,|Preferences...,", "ticked");
    s.window.screen = { 3200, 2000 };
    s.session->screenChanged();
    CHECK(s.window.heldWidth == 1000, "follows the screen");
    s.change(kKeyLockRelative, 0);
    CHECK(s.window.heldWidth == 500, "or stays");
    s.session->chosen(s.session->contextMenu()[0].id);
    CHECK(s.window.heldWidth == 0 && s.stored(kKeyLockWidth) == 0, "free again");
    s.session->chosen(s.session->contextMenu()[1].id);
    CHECK(s.window.heldHeight == 90 && s.stored(kKeyLockedHeight) == 90, "the height");
    s.said();
    s.session->chosen(s.session->contextMenu()[3].id);
    CHECK(s.said() == Said{ "preferences" } && s.window.raised == 1, "the preferences, brought forward");
    s.session->chosen(0);
    CHECK(s.said().empty(), "nothing chosen");

    Stage again({ { kKeyLockWidth, 1 }, { kKeyLockedWidth, 640 }, { kKeyLockHeight, 1 }, { kKeyLockedHeight, 20 } });
    CHECK(again.window.heldWidth == 640 && again.window.heldHeight == 0, "at the start, unless below the minimum");
}

void testLook() {
    TEST_CASE("the look");
    Stage s({ { kKeyColorMode, ColorModeDark }, { kKeyGlassBackground, 1 } });
    CHECK(s.window.mode == ColorModeDark && s.window.blur, "dark, on glass");
    s.change(kKeyColorMode, ColorModeLight);
    s.change(kKeyGlassBackground, 0);
    CHECK(s.window.mode == ColorModeLight && !s.window.blur, "light, on its colour");
    s.change(kKeyColorMode, 7);
    CHECK(s.window.mode == ColorModeSystem, "unknown: foobar2000's");
    CHECK(s.lines().empty(), "nothing to say");

    Stage bar({ { kKeyColorMode, ColorModeDark }, { kKeyGlassBackground, 1 }, { kKeyLockWidth, 1 }, { kKeyLockedWidth, 640 } }, HostSlot::Bar);
    CHECK(bar.window.mode == ColorModeSystem && !bar.window.blur && bar.window.heldWidth == 0, "JL Shell decides in its slots");
    CHECK(bar.lines() == Said{ "JL Shell slot: bar (compact)" }, "the console says which");
    CHECK(bar.session->contextMenu().size() == 1, "and there is nothing to lock");
}

void testMixer() {
    TEST_CASE("the mixer's sound");
    Stage s({ { kKeyControlsMode, ControlsMixer }, { kKeyMixerOutputBufferMs, 50 } });
    CHECK(s.said() == Said{ "mixer 50" }, "at the start");
    s.change(kKeyControlsMode, ControlsNone);
    CHECK(s.said() == Said{ "no mixer 50" }, "and with the settings");
}

}  // namespace

int main() {
    testTrack();
    testEnd();
    testEndInALoop();
    testDetail();
    testGrid();
    testChecks();
    testLoopChecks();
    testJoining();
    testWatchdog();
    testLocks();
    testLook();
    testMixer();
    return testsupport::summarize("SeekbarSessionTests");
}
