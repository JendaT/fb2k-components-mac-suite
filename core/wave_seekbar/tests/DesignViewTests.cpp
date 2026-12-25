//
//  DesignViewTests.cpp
//  foo_wave_seekbar_mac
//
//  DesignViewScenario.h against fixtures/design-view.txt, what version 2.3.0's
//  view did.
//

#include "DesignViewScenario.h"
#include "TestSupport.h"
#include "wave_seekbar/DesignViewModel.h"

#include <fstream>
#include <iterator>

using namespace jl::wave_seekbar;
using designview::Around;
using designview::Journal;

namespace {

FeaturesPtr track(double seconds) {
    auto f = std::make_shared<TrackFeatures>();
    f->duration = seconds;
    f->fineCount = 2;
    f->track.resize(kTrackRows * kTrackColumns * 4);
    f->spec.resize(kSpecBands * kTrackColumns);
    f->chroma.resize(kChromaBands * kTrackColumns);
    f->ssm.resize(kSsmSize * kSsmSize);
    f->fineFeat.resize(8);
    f->fineSpec.resize(2 * kFineBands);
    f->segments.resize(kMaxSegments * 4);
    return f;
}

class Platform final : public DesignViewPlatform {
public:
    Platform(Around &around, Journal &journal) : _a(around), _j(journal) {}
    double now() override { return _a.now; }
    Surface surface() override { return { { _a.w, _a.h }, _a.scale, _a.resizing, true }; }
    bool shown() override { return _a.shown; }
    double screenRate() override { return _a.hz; }
    bool startTicking(double rate) override { _j.add("  ticks at %g", rate); return true; }
    void setRate(double rate) override { _j.add("  rate %g", rate); }
    void stopTicking() override { _j.add("  stops"); }
    void compile(const std::string &design, uint64_t generation) override { _j.add("  compile %s, %d", design.c_str(), static_cast<int>(generation)); }
    void resizeTarget(PixelSize size) override { _j.add("  target %d x %d", static_cast<int>(size.width), static_cast<int>(size.height)); }
    void warmUp() override { _j.add("  warm up"); }
    bool behind() override { return _a.behind; }
    bool readLive(float *bands, float *stereo) override {
        if (!_a.live) return false;
        ++_reads;
        bands[0] = static_cast<float>(_reads);
        stereo[0] = static_cast<float>(-_reads);
        return true;
    }
    void failed(const std::string &message) override { ++failures; _j.add("  fails: %s", message.c_str()); }
    std::shared_ptr<const DesignFrameJob> last;
    int failures = 0;
    void draw(std::shared_ptr<const DesignFrameJob> job) override {
        last = job;
        const FrameInput &i = job->input;
        CHECK((job->design != nullptr) == (job->features != nullptr), "a design with its track, or neither");
        _j.frame({ job->design != nullptr, job->generation, i.position, i.duration, i.dt, i.sinceSeek, i.seekFrom, i.playing, i.scale, i.mouseX, i.mouseY, i.hover,
                   i.bpm, i.beatAnchor, i.background, i.accent, i.hot, i.dark, i.params, i.liveSpec[0], i.liveWave[0] });
    }

private:
    Around &_a;
    Journal &_j;
    int _reads = 0;
};

struct Core final : designview::Subject {
    Platform platform;
    DesignViewModel view;
    FeaturesPtr tracks[4] = { nullptr, track(180.0), track(95.5), std::make_shared<TrackFeatures>() };
    Core(Around &a, Journal &j) : platform(a, j), view(platform, true) {}

    void design(const std::string &slug, const std::vector<float> &params) override { view.setDesign(slug, params); }
    void params(const std::vector<float> &params) override { view.setParams(params); }
    void features(int which) override { view.setFeatures(tracks[which]); }
    void duration(double seconds) override { view.setDuration(seconds); }
    void reduced(bool on) override { view.setReducedQuality(on); }
    void position(double seconds, bool playing) override { view.setPosition(seconds, playing); }
    void seek(double from, double to) override { view.seek(from, to); }
    void jump(double to) override { view.jump(to); }
    void mouse(double x, double y) override { view.setMouse(jl::Point{ x, y }); }
    void mouseLeft() override { view.setMouse(std::nullopt); }
    void colours(designview::Colour background, designview::Colour wave, std::optional<designview::Colour> highlight) override {
        view.setColours(background, wave, highlight);
    }
    void grid(double bpm, double anchor) override { view.setBeatGrid(bpm, anchor); }
    void compiled(const std::string &slug, bool fine, uint64_t request) override {
        auto made = std::make_shared<CompiledDesign>();
        if (const DesignInfo *info = designInfo(slug)) made->design.info = *info;
        view.compiled(fine ? made : nullptr, "no luck", request);
    }
    void broke(uint64_t request) override { view.drawingFailed("broken", request); }
    void tick(double at) override { view.tick(at); }
    void sizeChanged() override { view.sizeChanged(); }
    void screenChanged() override { view.screenChanged(); }
    void moved() override { view.movedToWindow(); }
    void hiddenChanged(bool shown) override { view.visibilityChanged(shown); }
    void shutdown() override { view.shutdown(); }
};

void testScenario() {
    TEST_CASE("as 2.3.0's view");
    Around around;
    Journal journal;
    Core core(around, journal);
    designview::script(core, around, journal);
    std::ifstream file(JL_FIXTURES "/design-view.txt", std::ios::binary);
    const std::string was{ std::istreambuf_iterator<char>(file), {} };
    CHECK(was.size() > 100000 && journal.lines == was, "all lines are the same");
    if (journal.lines != was) {
        size_t at = 0;
        while (at < was.size() && at < journal.lines.size() && was[at] == journal.lines[at]) ++at;
        const size_t from = at > 400 ? at - 400 : 0;
        printf("was %s\n---\nis  %s\n", was.substr(from, 900).c_str(), journal.lines.substr(from, 900).c_str());
    }
}

// A view that plays a design, driven by hand; what is expected follows from the
// code of 2.3.0's view
struct Bench {
    Around around;
    Journal journal;
    Core core{ around, journal };
    Bench() {
        core.moved();
        core.duration(180.0);
        core.features(1);
        core.design("canyon-sun", {});
        core.compiled("canyon-sun", true, 1);
    }
    void play(double seconds) { designview::play(core, around, journal, seconds); }
    double shown() const { return core.platform.last ? core.platform.last->input.position : -1; }
    const DesignFrameJob &last() const { return *core.platform.last; }
};

void testNewTrackAfterSeek() {
    TEST_CASE("a new track just after a seek");
    Bench b;
    b.core.position(10.0, true);
    b.core.seek(10.0, 60.0);
    b.play(0.1);
    b.core.position(10.1, true);
    b.play(0.1);
    CHECK(b.shown() > 60.0 && b.shown() < 60.4, "a position from before the seek is passed over");
    b.core.features(0);
    b.core.features(2);
    b.core.position(3.0, true);
    b.play(0.1);
    CHECK(b.shown() > 3.0 && b.shown() < 3.2, "the new track's is not from before it");
}

void testResumeAfterSeek() {
    TEST_CASE("goes on just after a seek, still told the old position");
    Bench b;
    b.core.position(10.0, false);
    b.core.seek(10.0, 60.0);
    b.play(0.5);
    CHECK(b.shown() == 60.0, "paused where it went");
    b.core.position(10.0, true);
    b.play(0.1);
    CHECK(b.last().input.playing && b.shown() > 60.0 && b.shown() < 60.15, "from there, not half a second on");
}

void testLateError() {
    TEST_CASE("an error of a design that is gone");
    Bench b;
    b.core.design("changes", {});
    b.core.compiled("changes", true, 2);
    b.play(0.05);
    b.core.design("bar-loom", {});
    b.core.broke(1);
    b.play(0.05);
    CHECK(b.last().design && b.last().generation == 2, "the one that is drawn stays while the next compiles");
    b.core.broke(2);
    b.play(0.05);
    CHECK(!b.last().design && b.core.platform.failures == 0, "its own error takes it down, and the next gets its chance");
    b.core.compiled("bar-loom", true, 3);
    b.play(0.05);
    CHECK(b.last().design && b.last().generation == 3, "which it takes");
}

void testAfterShutdown() {
    TEST_CASE("after the end");
    Bench drawing;
    drawing.core.shutdown();
    drawing.core.broke(1);
    CHECK(drawing.core.platform.failures == 0, "the owner hears of no GPU error");
    Bench compiling;
    compiling.core.design("changes", {});
    compiling.core.shutdown();
    compiling.core.compiled("changes", false, 2);
    CHECK(compiling.core.platform.failures == 0, "nor of one of the compiler");
}

void testNoGpu() {
    TEST_CASE("a computer that can't draw them");
    Around around;
    Journal journal;
    Platform platform(around, journal);
    DesignViewModel view(platform, false);
    view.movedToWindow();
    view.setDesign("bar-loom", {});
    view.compiled(nullptr, "too old", 1);
    view.tick(around.now);
    CHECK(journal.lines == "  compile bar-loom, 1\n  fails: too old\n", "it says so and draws nothing");
}

}  // namespace

int main() {
    testScenario();
    testNewTrackAfterSeek();
    testResumeAfterSeek();
    testLateError();
    testAfterShutdown();
    testNoGpu();
    return testsupport::summarize("DesignView");
}
