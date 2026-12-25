//
//  SessionFakes.h
//  foo_wave_seekbar_mac
//
//  A SeekbarSession with everything around it: the player, the panel, the
//  loop DSP and the GPU designs only note what they are asked, and time is the
//  test's.
//

#pragma once

#include "SceneFakes.h"
#include "common/Numbers.h"
#include "wave_seekbar/SeekbarSession.h"

// The platform's: here only something to pass on
struct waveseek::gpu::TrackFeatures {
    bool whole = true;
};

namespace sessionfakes {

using namespace scenefakes;
using namespace picturefakes;
using namespace jl::wave_seekbar::settings;

using Said = std::vector<std::string>;

struct FakeSource final : SessionSource {
    Said said;
    double now = NAN;
    bool wanted = false;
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
    void wantFeatures(bool on) override { wanted = on; }
    void requestFeatures() override { said.push_back("features"); }
    double playbackTime() override { return now; }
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
    bool checks = false, slow = false, sight = true, blur = false;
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
    void startChecks(bool slowly) override { checks = true; slow = slowly; ++starts; }
    void stopChecks() override { checks = false; }
    void raisePreferences() override { ++raised; }
};

// A design's view that notes what it is told
struct FakeDesigns final : DesignPanel {
    Said said;
    std::string stored, refusal;
    bool there = false, shown = false;
    Rect rect;
    FeaturesPtr features;
    settings::ColourPair colours;
    int coloured = 0;
    double duration = 0, position = -1;
    bool plays = false;

    void say(const std::string &what) { said.push_back(what); }
    static std::string number(double v) { return num::fixed(v, 2); }

    std::string chosen() override { return stored; }
    std::string title(const std::string &design) override { return "The " + design; }
    bool available(std::string &reason) override { reason = refusal; return refusal.empty(); }
    const char *computer() const override { return "PC"; }
    bool complete(const waveseek::gpu::TrackFeatures &f) override { return f.whole; }
    void prepare(const std::string &design) override { say("prepare " + design); }
    void open() override { there = true; shown = false; say("open"); }
    bool isOpen() const override { return there; }
    void close() override { if (there) say("close"); there = shown = false; }
    void show(bool on) override { shown = on; }
    void place(const Rect &r) override { rect = r; }
    void setDesign(const std::string &design) override { say("design " + design); }
    void setParams(const std::string &design) override { say("params " + design); }
    void setColours(const settings::ColourPair &c) override { colours = c; ++coloured; }
    void setMouse(std::optional<Point> at) override { say(at ? "mouse " + number(at->x) + "," + number(at->y) : "no mouse"); }
    void setFeatures(FeaturesPtr f) override { features = std::move(f); }
    void setDuration(double seconds) override { duration = seconds; }
    void setPosition(double seconds, bool playing) override { position = seconds; plays = playing; }
    void seek(double from, double to) override { say("seek " + number(from) + " " + number(to)); }
    void jump(double to) override { say("jump " + number(to)); }
    void setBeatGrid(double bpm, double anchor) override { grid = number(bpm) + " " + number(anchor); }
    void releaseAudio() override { say("silence"); }
    void shutdown() override { say("shutdown"); }

    std::string grid;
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
    FakeDesigns designs;
    std::unique_ptr<SeekbarSession> session;

    explicit Stage(const std::vector<std::pair<const char *, int>> &stored = {}, HostSlot slot = HostSlot::Classic,
                   const std::string &design = {}) {
        designs.stored = design;
        services.clock = clock;
        services.executor = executor;
        services.settings = makeMemorySettings();
        services.text = std::make_shared<FixedTextMeasurer>(6, 12);
        services.log = log;
        for (const auto &[key, value] : stored) set(key, value);
        scene = std::make_unique<SeekbarScene>(view, painter, deck, services);
        session = std::make_unique<SeekbarSession>(*scene, source, window, slot, services, &designs);
        view.session = session.get();
        session->applyLook();
        session->begin();
    }
    void set(const char *key, int value) { services.settings->setInt(key, value); }
    int stored(const char *key) { return static_cast<int>(services.settings->getInt(key, -1)); }
    void change(const char *key, int value) {
        set(key, value);
        scene->reloadSettings();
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

}  // namespace sessionfakes
