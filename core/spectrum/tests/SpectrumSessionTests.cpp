//
//  SpectrumSessionTests.cpp
//
//  A panel through SessionScript.h against fixtures/session.txt, which the
//  Mac's controller wrote while it still kept these rules itself.
//

#include "common/tests/Fakes.h"
#include "spectrum/PanelMenu.h"
#include "spectrum/SpectrumSession.h"
#include "spectrum/tests/Recorded.h"
#include "spectrum/tests/SessionScript.h"

using namespace jl::spectrum;

namespace {
class Reader final : public SpectrumReader {
public:
    explicit Reader(session::Playback& playback, std::optional<std::int64_t>& ready) : _playback(playback), _ready(ready) {}
    bool isOpen() const override { return _open; }
    void open() override { _open = true; _playback.opened(); }
    void close() override { if (std::exchange(_open, false)) _playback.closed(); }
    void requestHistory(double) override {}
    bool now(double& time) override { return _playback.stream.time(time); }
    bool read(double from, double length, SpectrumAudio& audio) override {
        auto& s = _playback.stream;
        if (!s.read(from, length)) return false;
        audio = {s.samples.data(), s.channels, s.frames, s.rate};
        return true;
    }
    void noteReady(std::int64_t ms) override { _ready = ms; }
private:
    session::Playback& _playback;
    std::optional<std::int64_t>& _ready;
    bool _open = false;
};

struct Panel {
    explicit Panel(session::Playback& p)
        : playback(p), clock(std::make_shared<jl::ManualClock>()), session(std::make_unique<Reader>(p, ready), clock) {
        session.apply(*settings, fitting);
    }

    void now(double t) { time = t; }
    void enter() { inWindow = true; session.open(); session.start(time); }
    void leave() { inWindow = false; session.stop(); session.close(); playback.clear(); }
    void show() { session.start(time); }
    void hide() { session.stop(); session.clear(); playback.clear(); }
    void cover(bool on) { covered = on; }
    void frame(double t) {
        time = t;
        if (!session.isDue(t)) return;
        const auto f = session.frame(t, inWindow && !covered, [this] { return playback.stream.playing && !playback.paused; });
        if (f.live) playback.rate(session.sampleRate());
        if (const auto ms = std::exchange(ready, {})) playback.ready(*ms);
        if (f.lateBy) playback.firstLive(*f.lateBy);
        if (!f.changed) return;
        const auto& side = session.side();
        playback.levels(session.bars().data(), session.shadow().data(), session.peaks().data(), side.empty() ? nullptr : side.data(), session.bars().size());
    }
    void width(int bars) { fitting = bars; session.setFittingBars(bars); }
    void store(const std::string& key, int value) {
        settings->setInt("foo_jl_spectrum." + key, value);
        session.apply(*settings, fitting);
    }

    session::Playback& playback;
    std::unique_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<jl::ManualClock> clock;
    std::optional<std::int64_t> ready;
    SpectrumSession session;
    double time = 0;
    int fitting = 40;
    bool inWindow = false, covered = false;
};
}

TEST(sessionAsRecorded) {
    session::Playback playback;
    Panel panel(playback);
    record::compareWithFile(JL_FIXTURES "/session.txt", session::script(panel, playback, [&](double s) {
        panel.clock->advance(std::chrono::duration_cast<jl::MonoTime>(std::chrono::duration<double>(s)));
    }));
}

TEST(everyOtherRefreshOfAFastDisplay) {
    session::Playback playback;
    Panel panel(playback);
    int frames = 0;
    for (int i = 1; i <= 240; ++i) {
        const double now = 50 + i / 240.0;
        if (!panel.session.isDue(now)) continue;
        panel.session.frame(now, true, [] { return false; });
        ++frames;
    }
    CHECK_EQ(frames, 80);                 // of 4.17 ms every third
}

// Asked once per showing, not at every frame.
TEST(playbackIsAskedAtTheFirstSeenFrame) {
    session::Playback playback;
    Panel panel(playback);
    int asked = 0;
    const auto isPlaying = [&] { ++asked; return true; };
    panel.session.start(10);
    panel.session.frame(10.02, false, isPlaying);
    CHECK_EQ(asked, 0);
    panel.session.frame(10.04, true, isPlaying);
    panel.session.frame(10.06, true, isPlaying);
    CHECK_EQ(asked, 1);
    panel.session.frame(10.08, false, isPlaying);
    panel.session.frame(10.10, true, isPlaying);
    CHECK_EQ(asked, 2);
}

TEST(theMenu) {
    const auto text = [](bool full) {
        std::string out;
        for (const jl::MenuItem& i : panelMenu(full)) out += i.kind == jl::MenuItem::Kind::Separator ? "|" : i.title + (i.enabled ? "," : "-,");
        return out;
    };
    CHECK_EQ(text(false), "Full Screen,Reset Peaks,|Preferences...,");
    CHECK_EQ(text(true), "Exit Full Screen,Reset Peaks,|Preferences...,");
}

TEST(clicksOnThePanel) {
    using enum PanelClick;
    CHECK(clickOn({}) == ResetPeaks);
    CHECK(clickOn({.clicks = 2}) == FullScreen);
    CHECK(clickOn({.modifiers = jl::ModShift, .clicks = 2}) == FullScreen);
    CHECK(clickOn({.clicks = 3}) == None);
    for (const unsigned held : {jl::ModShift, jl::ModAlt, jl::ModPrimary}) CHECK(clickOn({.modifiers = held}) == None);
    CHECK(clickOn({.modifiers = jl::ModMacControl, .secondary = true}) == ContextMenu);
}

namespace {
struct Held {
    session::Playback playback;
    Panel panel{playback};
    double time = 100;

    explicit Held(int smoothing = SmoothingPeak) {
        panel.store("smoothing_mode", smoothing);
        panel.store("peak_hold_forever", 1);
        playback.stream.now = 10;
        panel.now(time);
        panel.enter();
        frames(30);
    }
    void frames(int count) {
        for (int i = 0; i < count; ++i) {
            time += 1.0 / 60;
            if (playback.stream.playing) playback.stream.now += 1.0 / 60;
            panel.frame(time);
        }
    }
    float peak() const { return *std::ranges::max_element(panel.session.peaks()); }
};
}

// Through a stop, and nothing is drawn for them once the levels are down.
TEST(heldPeaksStay) {
    for (const int smoothing : {SmoothingAttackDecay, SmoothingRms, SmoothingPeak}) {
        Held h(smoothing);
        const float peak = h.peak();
        CHECK(peak > 0.8f);
        h.playback.stream.playing = false;
        h.frames(1500);
        CHECK_EQ(h.peak(), peak);
        CHECK_EQ(*std::ranges::max_element(h.panel.session.bars()), 0.0f);
        h.playback.told.clear();
        h.frames(10);
        CHECK_EQ(h.playback.told, "");
        // A click restarts them, and that is drawn.
        h.panel.session.resetPeaks();
        h.frames(3);
        CHECK_EQ(h.peak(), 0.0f);
        CHECK_EQ(h.playback.told, " levels 40 0.000 0.000 0.000 -");
        h.playback.told.clear();
        h.panel.session.resetPeaks();                              // nothing to restart
        h.frames(3);
        CHECK_EQ(h.playback.told, "");
    }
}

TEST(heldPeaksStayWhileHidden) {
    Held h;
    const float peak = h.peak();
    h.playback.stream.playing = false;
    h.panel.hide();
    CHECK_EQ(h.peak(), peak);
    h.panel.show();
    h.playback.told.clear();
    h.frames(3);
    CHECK_EQ(h.playback.told, " levels 40 0.000 0.000 " + jl::num::fixed(peak, 3) + " -");
    h.panel.leave();                                               // the panel is gone, or in another window
    CHECK_EQ(h.peak(), 0.0f);

    Held falling;
    falling.panel.store("peak_hold_forever", 0);
    falling.panel.hide();
    CHECK_EQ(falling.peak(), 0.0f);
}

// They say nothing about another scale, and would never leave.
TEST(heldPeaksStartAgainWithAnotherScale) {
    for (const auto& [key, value] : std::vector<std::pair<std::string, int>>{
             {"peak_hold_forever", 0}, {"peak_hold", 0}, {"range_db", 60}, {"top_db", -10}, {"min_hz", 100}, {"stereo_mode", 1}}) {
        Held h;
        h.playback.stream.playing = false;
        h.frames(1500);
        CHECK(h.peak() > 0.8f);
        h.playback.told.clear();
        h.panel.store(key, value);
        h.frames(3);
        CHECK_EQ(h.peak(), 0.0f);
        CHECK(h.playback.told.starts_with(" levels 40 0.000 0.000 0.000"));
    }
    Held h;
    const float peak = h.peak();
    h.playback.stream.playing = false;
    h.panel.store("bar_color_dark", 1);
    h.panel.store("shadow_fall_speed", 10);
    CHECK_EQ(h.peak(), peak);
}

// While it plays they start from what is there.
TEST(aClickWithTheOptionOff) {
    Held h(SmoothingRms);
    h.panel.store("peak_hold_forever", 0);
    h.panel.store("peak_hold_ms", 2000);
    h.frames(60);
    h.playback.stream.signal = [](std::int64_t, unsigned) { return 0.0; };
    h.frames(60);
    CHECK(h.peak() > *std::ranges::max_element(h.panel.session.bars()) + 0.1f);
    h.panel.session.resetPeaks();
    CHECK_EQ(h.peak(), *std::ranges::max_element(h.panel.session.bars()));
    h.frames(1);
    CHECK_NEAR(static_cast<double>(h.peak()), static_cast<double>(*std::ranges::max_element(h.panel.session.bars())), 0.01);
}
