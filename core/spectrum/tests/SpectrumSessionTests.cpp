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
    CHECK_EQ(text(false), "Full Screen,|Preferences...,");
    CHECK_EQ(text(true), "Exit Full Screen,|Preferences...,");
}
