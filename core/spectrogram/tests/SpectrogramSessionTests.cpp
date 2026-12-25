#define _CRT_SECURE_NO_WARNINGS   // getenv in Recorded.h
//
//  SpectrogramSessionTests.cpp
//
//  A playing panel: which columns come when and which audio they hear, against
//  the recorded text (fixtures/session.txt), with an invented playback; which
//  refreshes become frames; and the panel's menu.
//

#include "spectrogram/PanelMenu.h"
#include "spectrogram/SpectrogramSession.h"
#include "spectrogram/tests/FakeSource.h"
#include "spectrogram/tests/Recorded.h"

using namespace jl::spectrogram;

namespace {
struct Panel {
    explicit Panel(FakePlayback& playback) : session(std::make_unique<FakeSource>(playback)) {
        session.apply(config::readAnalysis(*store));
    }
    void tick(double host) {
        if (!inWindow) return;
        int columns = 0;
        const auto phase = session.frame(host, rows, scale, [&](const float* levels, int count) {
            columns += count == rows;
            last.assign(levels, levels + count);
        });
        if (!phase) return;
        char text[60];
        std::snprintf(text, sizeof text, "%d at %.6f", columns, *phase);
        told += text;
    }
    void enter() { inWindow = true; session.open(); }
    void leave() { inWindow = false; session.close(); }
    void hide() { session.pause(); }
    void freeze() { session.toggleFrozen(); }
    void picture(int r, double s) { rows = r; scale = s; }
    void set(const char* key, int v) { store->setInt(key, v); session.apply(config::readAnalysis(*store)); }
    void scrollSpeed(int v) { set(config::kKeyScrollSpeed, v); }
    void fftSize(int v) { set(config::kKeyFftSize, v); }
    void channel(int v) { set(config::kKeyChannel, v); }
    std::string took() { return std::exchange(told, {}); }

    std::unique_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    SpectrogramSession session;
    bool inWindow = false;
    int rows = 300;
    double scale = 2;
    std::string told;
    std::vector<float> last;
};
}

TEST(columnsAreTheRecordedOnes) {
    FakePlayback playback;
    Panel panel(playback);
    checkRecorded(JL_FIXTURES "/session.txt", sessionScript(panel, playback));
}

// A stream whose rate is another one at every read is asked twice in a frame, not until it settles.
TEST(aRestlessRateIsReadAgainOnce) {
    struct Source final : AudioSource {
        explicit Source(int& reads) : _reads(reads) {}
        bool playing() override { return true; }
        bool open() override { return true; }
        void close() override {}
        unsigned streams() const override { return 1; }
        std::optional<double> now() override { return _now += 0.016; }
        Got read(double, double, AudioBlock& into) override {
            const bool settled = ++_reads > 1000;   // so that a missing limit fails the test and doesn't hang it
            into = {.samples = std::span<const double>(_sample), .channels = 1, .frames = 1,
                    .rate = settled || _reads % 2 ? 48000.0 : 96000.0};
            return Got::Audio;
        }
        int& _reads;
        double _now = 5;
        const double _sample[1] = {0};
    };
    int reads = 0, columns = 0, most = 0;
    SpectrogramSession session(std::make_unique<Source>(reads));
    session.apply(config::readAnalysis(*jl::makeMemorySettings()));
    for (int i = 0; i < 10; ++i) {
        const int before = reads;
        session.frame(i * 0.016, 300, 2, [&](const float*, int) { ++columns; });
        most = std::max(most, reads - before);
    }
    CHECK_EQ(most, 2);
    CHECK_EQ(columns, 0);
}

// The levels handed over are the engine's for the window around the column's time.
TEST(aColumnHearsItsOwnWindow) {
    FakePlayback playback;
    Panel panel(playback);
    panel.enter();
    panel.channel(config::ChannelSide);
    panel.set(config::kKeySlopeTenths, 30);
    playback.time = 5;
    for (int i = 0; i < 10; ++i) {
        playback.time += 0.016;
        playback.trace.clear();
        panel.tick(i * 0.016);
    }
    const double start = std::strtod(playback.trace.substr(playback.trace.rfind(' ')).c_str(), nullptr);
    CHECK(start > 4.9 && start < 5.2);

    SpectrogramEngine engine;
    engine.configure(config::readAnalysis(*panel.store).engine);
    engine.setRows(300);
    std::vector<float> samples, levels(300);
    WindowReader reader(std::make_unique<FakeSource>(playback));
    const int length = engine.windowLength();
    CHECK(reader.read(start + 0.5 * length / 44100.0, length, config::ChannelSide, samples));
    engine.renderColumn(samples.data(), levels.data());
    CHECK_EQ(panel.last.size(), levels.size());
    double off = 0, sum = 0;
    for (std::size_t i = 0; i < std::min(levels.size(), panel.last.size()); ++i) {
        off = std::max(off, std::fabs(double(levels[i]) - double(panel.last[i])));
        sum += levels[i];
    }
    CHECK(sum > 1);
    CHECK_NEAR(off, 0, 1e-6);
}

TEST(whichRefreshesAreFrames) {
    const auto framesOf = [](double hz) {
        FramePacer pacer;
        int frames = 0;
        for (int i = 0; i < static_cast<int>(hz); ++i) {
            const double host = 100 + i / hz;
            if (!pacer.due(host)) continue;
            pacer.drawn(host);
            ++frames;
        }
        return frames;
    };
    CHECK_EQ(framesOf(60), 60);
    CHECK_EQ(framesOf(90), 90);
    CHECK_EQ(framesOf(120), 60);
    CHECK_EQ(framesOf(144), 72);
    CHECK_EQ(framesOf(240), 80);
    FramePacer pacer;
    pacer.drawn(5);
    CHECK(!pacer.due(5.01));
    CHECK(pacer.due(5.0106));
    pacer.restart();
    CHECK(pacer.due(5.001));
}

TEST(theMenu) {
    const auto text = [](bool fullScreen, bool frozen) {
        std::string out;
        for (const jl::MenuItem& i : panelMenu(fullScreen, frozen))
            out += i.kind == jl::MenuItem::Kind::Separator ? "|" : std::to_string(i.id) + i.title + (i.checked ? "*" : "") + (i.enabled ? "," : "-,");
        return out;
    };
    CHECK_EQ(text(false, false), "1Full Screen,|2Freeze,3Clear,|4Preferences...,");
    CHECK_EQ(text(true, true), "1Exit Full Screen,|2Freeze*,3Clear,|4Preferences...,");
}
