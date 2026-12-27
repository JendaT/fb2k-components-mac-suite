#include "spectrum/SpectrumEngine.h"
#include "spectrum/tests/EngineRecord.h"
using namespace jl;
using namespace jl::spectrum;

TEST(asRecorded) { record::compare(false); }

namespace {
struct Player {
    scenarios::FakeStream stream;
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    record::FakeReader* reader = nullptr;
    std::unique_ptr<SpectrumEngine> engine;

    explicit Player(EngineSettings settings = {}) {
        stream.now = 10.0;
        stream.signal = [this](std::int64_t i, unsigned) { return 0.5 * scenarios::sineAt(1000.0, stream.rate, i); };
        auto owned = std::make_unique<record::FakeReader>(stream);
        reader = owned.get();
        engine = std::make_unique<SpectrumEngine>(std::move(owned), clock);
        engine->configure(settings);
    }
    bool frame(double seconds = 1.0 / 60.0) {
        stream.now += seconds;
        clock->advance(std::chrono::milliseconds(16));
        return engine->tick(1.0 / 60.0);
    }
    bool frames(int n) {
        bool live = false;
        for (int i = 0; i < n; ++i) live = frame();
        return live;
    }
    float loudest() const { return *std::max_element(engine->bars().begin(), engine->bars().end()); }
};
EngineSettings bank() {
    EngineSettings s;
    s.analysis = AnalysisFilterBank;
    s.barCount = 27;
    s.smoothingMode = SmoothingRms;
    return s;
}
}

// Timed from the first frame that had a playback time.
TEST(readyIsToldOncePerStream) {
    Player p;
    p.stream.playing = false;
    p.frames(5);
    CHECK_EQ(p.stream.logged, 0);
    p.stream.playing = true;
    p.stream.last = 0.0;                                           // no audio yet
    p.frames(10);
    CHECK_EQ(p.stream.logged, 0);
    p.stream.last = 1e9;
    CHECK(p.frame());
    CHECK_EQ(p.stream.logged, 1);
    CHECK_EQ(p.reader->readyMs, 160);
    p.frames(20);
    p.engine->reset();                                             // hidden and shown again: the same stream
    p.frames(20);
    CHECK_EQ(p.stream.logged, 1);
    CHECK_EQ(p.stream.opened, 1);
    p.engine->suspend();
    CHECK(p.frame());
    CHECK_EQ(p.stream.opened, 2);
    CHECK_EQ(p.stream.logged, 2);
    CHECK_EQ(p.reader->readyMs, 0);
}

TEST(aStopWhileWaitingStartsTheTimeAgain) {
    Player p;
    p.stream.last = 0.0;
    p.frames(10);
    p.stream.playing = false;
    p.frame();
    p.stream.playing = true;
    p.frames(2);
    p.stream.last = 1e9;
    p.frame();
    CHECK_EQ(p.reader->readyMs, 32);
}

TEST(pausedBarsStayUp) {
    for (const EngineSettings& settings : {EngineSettings{}, bank()}) {
        Player p(settings);
        p.frames(60);
        const float before = p.loudest();
        CHECK(before > 0.5f);
        for (int i = 0; i < 60; ++i) CHECK(p.frame(0.0));
        CHECK_NEAR(static_cast<double>(p.loudest()), static_cast<double>(before), 0.02);
    }
}

TEST(aSeekGoesOnFromTheNewPlace) {
    for (const EngineSettings& settings : {EngineSettings{}, bank()}) {
        for (const double to : {3.0, 500.0}) {
            Player p(settings);
            p.frames(60);
            const float before = p.loudest();
            p.stream.now = to;
            CHECK(p.frame());
            CHECK_NEAR(static_cast<double>(p.loudest()), static_cast<double>(before), 0.05);
        }
    }
}

TEST(aGapRunsDownAndComesBack) {
    for (const EngineSettings& settings : {EngineSettings{}, bank()}) {
        Player p(settings);
        p.frames(60);
        const float before = p.loudest();
        p.stream.last = 0.0;                                       // time goes on, audio is missing
        CHECK(!p.frames(30));
        CHECK(p.loudest() < before);
        CHECK(p.engine->isActive());
        p.stream.last = 1e9;
        CHECK(p.frames(60));
        CHECK_NEAR(static_cast<double>(p.loudest()), static_cast<double>(before), 0.02);
    }
}

TEST(anotherRateMovesNoBar) {
    for (const EngineSettings& settings : {EngineSettings{}, bank()}) {
        const auto top = [](const Player& p) { return std::max_element(p.engine->bars().begin(), p.engine->bars().end()) - p.engine->bars().begin(); };
        Player p(settings);
        p.frames(60);
        CHECK_EQ(p.engine->sampleRate(), 44100.0);
        const auto before = top(p);
        p.stream.rate = 96000.0;
        CHECK(p.frames(60));
        CHECK_EQ(p.engine->sampleRate(), 96000.0);
        CHECK_EQ(top(p), before);
    }
}

// Up at once, then down in a straight line, also when the audio ends.
TEST(peakSmoothingFallsAtItsRelease) {
    for (EngineSettings settings : {EngineSettings{}, bank()}) {
        settings.smoothingMode = SmoothingPeak;
        settings.releaseFall = 0.004f;
        double amplitude = 0.5;
        Player p(settings);
        p.stream.signal = [&](std::int64_t i, unsigned) { return amplitude * scenarios::sineAt(1000.0, p.stream.rate, i); };
        p.frames(60);
        const double loud = p.loudest();
        CHECK(loud > 0.8);
        amplitude = 0.05;                                          // 20 dB down: a quarter of the height
        p.frames(30);                                              // the audio before the change is out of the frame
        const double falling = p.loudest();
        p.frames(10);
        CHECK_NEAR(static_cast<double>(p.loudest()), falling - 0.04, 1e-4);
        p.frames(60);
        const double quiet = p.loudest();
        CHECK_NEAR(quiet, loud - 0.25, 0.01);
        amplitude = 0.5;
        p.frames(8);
        CHECK_NEAR(static_cast<double>(p.loudest()), loud, 0.01);
        p.stream.playing = false;
        p.frames(50);
        CHECK_NEAR(static_cast<double>(p.loudest()), loud - 0.2, 0.01);
        p.frames(250);
        CHECK_EQ(p.loudest(), 0.0f);
    }
}

// A tone on the left, a louder one on the right.
TEST(channelsShowTheirOwnTones) {
    struct Shown { double low, high; };                            // the levels at 300 Hz and at 3 kHz, in dB
    const auto shown = [](EngineSettings settings, int mode, unsigned channels) {
        settings.stereoMode = mode;
        settings.minHz = 20;
        settings.maxHz = 20000;
        settings.barCount = settings.analysis == AnalysisFilterBank ? 31 : 60;
        Player p(settings);
        p.stream.channels = channels;
        p.stream.signal = [&](std::int64_t i, unsigned c) {
            return c == 0 ? 0.1 * scenarios::sineAt(1000 * std::pow(10, -0.5), p.stream.rate, i) : 0.5 * scenarios::sineAt(1000 * std::pow(10, 0.5), p.stream.rate, i);
        };
        p.frames(120);
        const auto& bars = p.engine->bars();
        const auto dB = [&](double from, double to) {
            const auto n = static_cast<double>(bars.size());
            return static_cast<double>(*std::max_element(bars.begin() + std::lround(from * n), bars.begin() + std::lround(to * n))) * 80 - 80;
        };
        CHECK_EQ(p.engine->side().empty(), mode != StereoMidSide);
        return Shown{dB(0.3, 0.5), dB(0.63, 0.83)};
    };
    for (const EngineSettings& settings : {EngineSettings{}, bank()}) {
        const auto check = [&](int mode, unsigned channels, double low, double high) {
            const Shown s = shown(settings, mode, channels);
            for (const auto& [got, expected] : {std::pair{s.low, low}, std::pair{s.high, high}}) {
                if (expected < -60) CHECK(got < -60);
                else CHECK_NEAR(got, expected, 1.5);
            }
        };
        check(StereoMono, 2, -26, -12);
        check(StereoLeft, 2, -20, -99);
        check(StereoRight, 2, -99, -6);
        check(StereoLouder, 2, -20, -6);
        for (const int mode : {StereoLeft, StereoRight, StereoLouder}) check(mode, 1, -20, -99);   // the only channel
    }
}
