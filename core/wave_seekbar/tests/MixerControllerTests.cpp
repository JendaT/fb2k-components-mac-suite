//
//  MixerControllerTests.cpp
//  foo_wave_seekbar_mac
//
//  The mixer against the real loop engine: the scenarios of MixerBench.h,
//  line by line against fixtures/mixer.txt, which was recorded from the Mac's
//  seekbar (its MixerReferenceTests). Then what the log doesn't show.
//

#include "MixerBench.h"
#include "TestSupport.h"
#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/ZoomRange.h"

#include <algorithm>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <sstream>

using namespace jl::wave_seekbar;
using mixerbench::Bench;

namespace {

struct BenchDeck final : MixerDeck {
    explicit BenchDeck(Bench &b) : bench(b) {}
    bool running() override { return bench.dsp; }
    uint64_t armSeek(double target, const LoopAction *then, double playFrom) override { return bench.armSeek(target, then, playFrom); }
    uint64_t act(const LoopAction &action) override { return bench.act(action); }
    void sync(uint64_t epoch, double t0) override { bench.sync(epoch, t0); }
    LoopStatus status() override { return bench.status(); }
    double playedSinceSeek() override { return bench.playedSinceSeek(); }
    void releaseClock() override { bench.releaseClock(); }
    void setLowLatency(const void *owner, bool on) override { bench.setLowLatency(owner, on); }
    void setReserve(const void *owner, double seconds, double cap) override { bench.setReserve(owner, seconds, cap); }
    void clearReserve(const void *owner) override { bench.clearReserve(owner); }
    int outputBufferMs() override { return 100; }
    Bench &bench;
};

struct BenchGrid final : MixerGrid {
    explicit BenchGrid(const mixerbench::Grid &g) : grid(g) {}
    GridAt at(double seconds, bool follow) const override {
        const auto [bpm, anchor] = grid.at(seconds, follow);
        return { bpm, anchor };
    }
    std::vector<double> beats(double duration, bool follow) const override { return grid.beats(duration, follow); }
    std::vector<double> phraseStarts(bool follow) const override { return grid.phraseStarts(follow); }
    const mixerbench::Grid grid;
};

struct BenchLog final : jl::Log {
    explicit BenchLog(Bench &b) : bench(b) {}
    void line(std::string_view text) override { bench.add("  console: [WaveSeek] " + std::string(text)); }
    Bench &bench;
};

// A seekbar without a picture: what the Mac's view does around the mixer
class PlainSeekbar final : public mixerbench::Seekbar, public MixerHost {
public:
    explicit PlainSeekbar(Bench &b)
        : bench(b), deck(b), store(jl::makeMemorySettings()),
          mixer(*this, deck, std::make_shared<mixerbench::BenchClock>(), std::make_shared<mixerbench::BenchExecutor>(), store,
                std::make_shared<BenchLog>(b)) {
        mixerbench::current = &b;
    }
    ~PlainSeekbar() override { mixerbench::current = nullptr; }

    // mixerbench::Seekbar
    void settings(const mixerbench::Settings &s) override {
        chosen = s.mixer;
        follow = s.follow;
        mixer.configure(s.mixer, s.beatSize, s.snap, s.follow);
    }
    void track(double seconds, const mixerbench::Grid *grid) override {
        length = seconds;
        mixer.setGrid(grid ? std::make_shared<BenchGrid>(*grid) : nullptr);
    }
    void playing(bool on) override { isPlaying = on; }
    void check(double position) override {
        mixer.check(position);
        position = mixer.displayedTimeFor(position);
        if (length > 0.0) fraction = position / length;
    }
    void seeked(double seconds) override {
        if (!mixer.ownSeekPending(seconds) && length > 0.0) fraction = seconds / length;
    }
    void checksStopped() override { mixer.checksStopped(); }
    void hover(bool on) override {
        hovering = on;
        mixer.updateLowLatency();
    }
    void press(double x, bool option) override {
        seeking = false;
        if (option && mixer.beginLoopDrag(secondsAt(x))) return;
        seeking = true;
        mixer.beginClick();
        click(x);
    }
    void drag(double x) override {
        if (mixer.loopDragging()) {
            mixer.dragLoop(secondsAt(x));
        } else if (seeking) {
            mixer.setDragging(true);
            click(x);
            mixer.setDragging(false);
        }
    }
    void release() override {
        seeking = false;
        mixer.endLoopDrag();
    }
    void jump(int beats, bool option) override { mixer.jump(beats, option); }
    void size(int beats) override {
        mixer.chooseSize(beats);
        CHECK(store->getInt(settings::kKeyBeatSize, 0) == beats, "the size is stored");
    }
    void loop() override { mixer.toggleLoop(); }
    void snap() override {
        const bool on = mixer.snap();
        mixer.toggleSnap();
        CHECK(mixer.snap() != on, "Snap is stored and read again");
    }
    double cursor() override { return fraction * mixerbench::kDuration; }
    std::string state() override {
        const auto text = [](const BeatLoop &loop) {
            return Bench::number(loop.start) + "-" + Bench::number(loop.end) + " #" + std::to_string(loop.firstBeat);
        };
        std::string out = "size " + std::to_string(mixer.beatSize()) + (mixer.snap() ? " snap" : "");
        if (mixer.loop().active()) out += " loop " + text(mixer.loop());
        if (mixer.loopDragging()) out += " drag " + text(mixer.shownLoop());
        return out;
    }

    // MixerHost
    double duration() override { return length; }
    bool playing() override { return isPlaying; }
    bool trackShown() override { return length > 0.0; }
    double playbackTime() override { return bench.position(); }
    void showCursor(double seconds) override { fraction = seconds / length; }
    void seek(double seconds) override { bench.seek(seconds); }
    void redraw() override { redraws++; }
    bool attended() override { return hovering; }
    void settingsChanged() override {
        mixer.configure(chosen, mixer.beatSize(), store->getBool(settings::kKeySnapToBeat, false), follow);
    }
    void jumpAsked() override { asked++; }
    void jumpTaken(double from) override { takenFrom = from; }
    void seekShown() override { seeks++; }

    int redraws = 0, asked = 0, seeks = 0;
    double takenFrom = NAN;

private:
    static double clamped(double v) { return std::clamp(v, 0.0, 1.0); }
    double secondsAt(double x) const { return clamped(ZoomRange().positionAt(x / mixerbench::kWidth)) * length; }
    void click(double x) {
        if (length <= 0.0) return;
        const auto to = mixer.clickAt(ZoomRange().positionAt(clamped(x / mixerbench::kWidth)) * length);
        if (!to) return;
        if (mixer.throughDeck()) mixer.play(*to);
        else bench.seek(to->seconds);
    }

    Bench &bench;
    BenchDeck deck;
    std::shared_ptr<jl::SettingsStore> store;
    bool chosen = false, follow = false, hovering = false, seeking = false, isPlaying = false;
    double length = 0.0, fraction = 0.0;

public:
    MixerController mixer;
};

std::vector<std::string> linesOf(const std::string &text) {
    std::vector<std::string> out;
    std::istringstream in(text);
    for (std::string line; std::getline(in, line);) out.push_back(line);
    return out;
}

// Alike but for a last decimal: processors round differently
bool alike(const std::string &a, const std::string &b) {
    const char *x = a.c_str(), *y = b.c_str();
    const auto digit = [](char c) { return c >= '0' && c <= '9'; };
    while (*x && *y) {
        if (!digit(*x) || !digit(*y)) {
            if (*x++ != *y++) return false;
            continue;
        }
        char *endX = nullptr, *endY = nullptr;
        const double u = std::strtod(x, &endX), v = std::strtod(y, &endY);
        const std::string number(x, static_cast<size_t>(endX - x));
        const size_t point = number.find('.');
        const double unit = point == std::string::npos ? 0.0 : std::pow(10.0, -static_cast<double>(number.size() - point - 1));
        if (std::fabs(u - v) > 1.001 * unit) return false;
        x = endX;
        y = endY;
    }
    return *x == *y;
}

void testScenarios() {
    TEST_CASE("scenarios");
    const std::string log = mixerbench::play([](Bench &bench) { return std::make_unique<PlainSeekbar>(bench); });
    std::ifstream in(JL_FIXTURES "/mixer.txt", std::ios::binary);
    const std::vector<std::string> now = linesOf(log),
                                   recorded = linesOf({ std::istreambuf_iterator<char>(in), {} });
    CHECK(now.size() == recorded.size() && now.size() > 1000, "as many lines as recorded");
    int shown = 0;
    std::string part;
    for (size_t i = 0; i < std::min(now.size(), recorded.size()); ++i) {
        if (recorded[i].starts_with("#")) part = recorded[i];
        const bool ok = alike(now[i], recorded[i]);
        if (!ok && ++shown > 20) break;
        CHECK(ok, (part + " line " + std::to_string(i + 1) + ": got '" + now[i] + "', recorded '" + recorded[i] + "'").c_str());
    }
}

// What is heard goes on in the beat, by the samples that come out
void testBeatHolds() {
    TEST_CASE("the beat holds");
    Bench bench;
    PlainSeekbar seekbar(bench);
    bench.seekbar = &seekbar;
    const mixerbench::Grid grid;    // 0.5 s a beat
    seekbar.settings({ true, 8, true, true });
    seekbar.track(mixerbench::kDuration, &grid);
    bench.start(30.0);
    seekbar.hover(true);
    bench.run(3.0);
    // The place within the beat, on a clock that goes on from here
    const double start = bench.heard() - bench.now();
    const auto off = [&] {
        const double beats = (bench.heard() - bench.now() - start) / 0.5;
        return std::fabs(beats - std::round(beats)) * 0.5;
    };
    const auto after = [&](const char *what) {
        for (int i = 0; i < 4; ++i) {
            bench.run(0.4);
            CHECK(off() <= 0.0011, (std::string(what) + ": " + std::to_string(off()) + " s off").c_str());
            CHECK_NEAR(seekbar.cursor(), bench.heard(), 0.0171, "the cursor is where the sound is");
        }
    };
    after("untouched");
    seekbar.jump(16, false);
    after("a jump");
    seekbar.press(333.0, false);
    seekbar.release();
    after("a click with Snap");
    seekbar.loop();
    after("a loop");
    seekbar.size(2);
    after("a shorter loop");
    seekbar.jump(8, true);
    after("the loop moved");
    seekbar.loop();
    after("the loop off");
    CHECK(seekbar.seeks == 0, "without a seek");
}

void testHost() {
    TEST_CASE("what the seekbar is told");
    Bench bench;
    {
        PlainSeekbar seekbar(bench);
        bench.seekbar = &seekbar;
        const mixerbench::Grid grid;
        seekbar.settings({});
        seekbar.track(mixerbench::kDuration, &grid);
        CHECK(std::isnan(seekbar.mixer.shownOutput()), "nothing shown through the DSP yet");
        CHECK(!seekbar.mixer.ownSeekPending(0.0), "no seek of its own");
        bench.start(30.0);
        bench.run(0.5);
        CHECK(std::isnan(seekbar.mixer.shownOutput()), "nor while the audio is untouched");
        bench.run(2.5);
        seekbar.jump(8, false);
        CHECK(seekbar.asked == 1 && std::isnan(seekbar.takenFrom), "a jump is asked for");
        bench.run(0.05);
        CHECK(std::isfinite(seekbar.takenFrom) && seekbar.mixer.shownOutput() < seekbar.takenFrom, "taken, and not heard yet");
        bench.run(0.2);
        CHECK(seekbar.mixer.shownOutput() >= seekbar.takenFrom && seekbar.seeks == 0, "then it is heard");
        seekbar.jump(-32, false);
        CHECK(seekbar.asked == 2 && seekbar.seeks == 1, "one that is a seek shows at once");
        const double sent = seekbar.cursor() - 17.0;
        CHECK(seekbar.mixer.ownSeekPending(77.0), "until the DSP has it, every seek is its own");
        bench.run(0.5);
        CHECK(seekbar.mixer.ownSeekPending(sent) || seekbar.mixer.ownSeekPending(0.0), "then for 2 s the place it was sent to");
        CHECK(!seekbar.mixer.ownSeekPending(77.0), "but no other");
        const int redraws = seekbar.redraws;
        seekbar.loop();
        CHECK(seekbar.redraws > redraws, "a loop redraws");
        CHECK(&seekbar.mixer.shownLoop() == &seekbar.mixer.loop(), "the loop is shown where it is");
        // Its end by seeking is on its way when the seekbar goes
        bench.dsp = false;
        bench.run(3.5);
    }
    CHECK(bench.log.ends_with("  reserve cleared\n"), "gone, it asks nothing more of the DSP");
}

// The seek for a loop's end is dropped when the loop changes before it
void testLoopEndDropped() {
    TEST_CASE("a loop's end dropped");
    Bench bench;
    bench.dsp = false;
    PlainSeekbar seekbar(bench);
    bench.seekbar = &seekbar;
    const mixerbench::Grid grid;
    seekbar.settings({ true, 2, false, true });
    seekbar.track(mixerbench::kDuration, &grid);
    bench.start(30.0);
    bench.run(1.0);
    seekbar.loop();
    bench.run(0.5);
    const double end = seekbar.mixer.loop().end;
    while (bench.position() < end - 0.02) bench.run(0.001);     // looked at within the lookahead: scheduled
    const int seeks = seekbar.seeks;
    seekbar.size(4);
    bench.run(0.5);
    CHECK(seekbar.seeks == seeks && bench.position() > end + 0.4, "the longer loop plays on");
    seekbar.size(2);
    bench.run(0.1);
    CHECK(seekbar.seeks == seeks + 1, "the shorter one again goes back");

    // Just past the end, but not from inside: it plays on, the loop waits
    bench.run(0.3);
    bench.seekElsewhere(end + 5.0);
    bench.run(0.3);
    bench.seekElsewhere(end + 0.2);
    bench.run(1.0);
    CHECK(seekbar.seeks == seeks + 1 && bench.position() > end + 1.0, "past the loop it plays on");

    // Paused between the look and the end
    bench.seekElsewhere(end - 0.5);
    bench.run(0.3);
    while (bench.position() < end - 0.02) bench.run(0.001);
    bench.pause(true);
    bench.run(0.5);
    CHECK(seekbar.seeks == seeks + 1, "no seek while paused");
}

// With Snap on the beat at the loop's end: past the loop, not back inside
void testClickAtLoopEnd() {
    TEST_CASE("a click at the loop's end");
    Bench bench;
    PlainSeekbar seekbar(bench);
    bench.seekbar = &seekbar;
    const mixerbench::Grid grid;
    seekbar.settings({ true, 8, true, true });
    seekbar.track(mixerbench::kDuration, &grid);
    bench.start(30.0);
    seekbar.hover(true);
    bench.run(3.0);
    seekbar.loop();
    const BeatLoop loop = seekbar.mixer.loop();
    for (const double wait : { 0.6, 0.75, 1.0 }) {      // at other places within the beat
        bench.run(wait);
        seekbar.press(loop.end * 10.0, false);
        seekbar.release();
        bench.run(0.4);
        CHECK(bench.heard() >= loop.end && bench.heard() < loop.end + 1.0, "past the end, within a beat of it");
        CHECK(seekbar.seeks == 0 && seekbar.mixer.loop().active(), "without a seek, and the loop stays set");
        seekbar.press(loop.start * 10.0, false);
        seekbar.release();
    }
}

void testConsoleNumbers() {
    TEST_CASE("console numbers");
    const std::pair<std::string, std::string> cases[] = {
        { consoleNumber(0.0, 2), "0.00" },        { consoleNumber(1.005, 2), "1.00" },   { consoleNumber(12.345, 1), "12.3" },
        { consoleNumber(0.125, 2), "0.13" },      { consoleNumber(-0.125, 2), "-0.13" }, { consoleNumber(-0.001, 2), "-0.00" },
        { consoleNumber(0.0499, 3), "0.050" },    { consoleNumber(80.5, 2), "80.50" },   { consoleNumber(2.5, 0), "3" },
        { consoleNumber(NAN, 3), "0.000" },       { consoleNumber(99.9999, 3), "100.000" },
    };
    for (const auto &[got, expected] : cases) CHECK(got == expected, ("got " + got + ", expected " + expected).c_str());
}

}  // namespace

int main() {
    testScenarios();    // first: some lines come once per process
    testBeatHolds();
    testHost();
    testLoopEndDropped();
    testClickAtLoopEnd();
    testConsoleNumbers();
    return testsupport::summarize("MixerControllerTests");
}
