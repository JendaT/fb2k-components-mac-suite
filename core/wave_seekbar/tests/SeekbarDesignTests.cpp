//
//  SeekbarDesignTests.cpp
//  foo_wave_seekbar_mac
//
//  A GPU design in place of Classic: when it is shown and what it is told,
//  when Classic steps in, and what the scene still draws over it.
//

#include "SessionFakes.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;
using namespace scenefakes;
using namespace sessionfakes;

namespace {

FeaturesPtr someFeatures(bool whole = true) {
    auto f = std::make_shared<TrackFeatures>();
    if (!whole) return f;
    f->duration = 60.0;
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

struct Designed : Stage {
    explicit Designed(const std::vector<std::pair<const char *, int>> &stored = {}) : Stage(stored, HostSlot::Classic, "moon") {}
    Said told() { return std::exchange(designs.said, {}); }
    // A track with all it needs
    void playWhole() {
        play();
        session->waveform(&data);
        session->features(someFeatures());
        said();
        told();
    }
    FakeCanvas draw() {
        FakeCanvas canvas;
        scene->draw(canvas);
        return canvas;
    }
    void choose(const char *design) {
        designs.stored = design;
        session->settingsChanged();
    }
};

void testShown() {
    TEST_CASE("a design is shown");
    Designed s({ { kKeyGlassBackground, 1 }, { kKeyZoomDetail, 1 } });
    CHECK(s.told() == Said{ "prepare moon" } && !s.designs.there && s.source.wanted, "made ready before the first track");
    CHECK(s.window.blur && !s.scene->designActive(), "Classic until then");
    s.said();
    s.scene->pointerEntered({ 30, 40 });
    s.play();
    CHECK(s.told() == (Said{ "open", "design moon", "mouse 30.00,40.00" }) && s.designs.coloured > 0, "its view, with what it has to know");
    CHECK(s.designs.shown && s.scene->designActive() && s.scene->designWaiting() && !s.window.blur, "over nothing, and waiting");
    CHECK(s.designs.rect == s.scene->designRect() && s.designs.duration == 60.0 && s.designs.plays && s.designs.position == 0.0, "in place");
    CHECK(s.said() == Said{ "waveform" }, "one scan brings it all");
    s.session->waveform(&s.data);
    CHECK(s.said() == Said{ "features" } && s.scene->designWaiting(), "asked for when it didn't");
    const auto features = someFeatures();
    s.session->features(features);
    CHECK(s.designs.features == features && !s.scene->designWaiting(), "there");
    s.session->features(nullptr);
    CHECK(s.designs.features == features && s.scene->designActive(), "a later failure takes nothing away");
    s.session->detail(std::make_shared<const WaveformDetail>());
    CHECK(!s.scene->detail(), "fine detail is Classic's");
    s.session->waveform(&s.data);
    CHECK(s.said().empty(), "nothing more to ask for");

    s.session->settingsChanged();
    CHECK(s.told() == Said{ "design moon" }, "again at every change: its quality may be another");
    s.said();
    s.choose("sun");
    CHECK(s.told() == Said{ "design sun" }, "another one in the same view");
    s.session->designParamsChanged();
    CHECK(s.told() == Said{ "params sun" }, "a slider");
    s.choose("");
    CHECK(s.told() == Said{ "close" } && !s.scene->designActive() && !s.source.wanted && s.window.blur, "Classic again");
    CHECK(s.said() == (Said{ "no mixer 100", "detail", "no mixer 100", "detail" }), "with its detail");
    s.session->designParamsChanged();
    CHECK(s.told().empty(), "nobody to tell");
}

void testNoFeatures() {
    TEST_CASE("a track without features");
    Designed s({ { kKeyZoomDetail, 1 } });
    s.play();
    s.session->waveform(&s.data);
    s.said();
    s.session->features(nullptr);
    CHECK(s.lines() == Said{ "No analysis for the design for this track, drawing Classic" }, "said");
    CHECK(!s.scene->designActive() && !s.designs.shown && s.designs.there, "Classic for it");
    CHECK(s.said() == Said{ "detail" }, "with the detail it wants");
    s.play();
    CHECK(s.scene->designActive() && s.designs.shown, "the next may have some");
    s.session->features(someFeatures(false));
    CHECK(!s.scene->designActive(), "incomplete ones are none");
    s.play();
    s.session->waveform(nullptr);
    CHECK(!s.scene->designActive() && !s.scene->waveform(), "nor has a track that can't be read");
    s.play();
    s.session->features(someFeatures());
    s.session->waveform(nullptr);
    CHECK(s.scene->designActive(), "unless they came");
}

void testFailures() {
    TEST_CASE("a design that can't be drawn");
    Designed s;
    s.playWhole();
    s.designs.failed("no luck");
    CHECK(s.told() == Said{ "close" } && !s.designs.there, "its view is gone when failed returns");
    CHECK(s.lines() == Said{ "The moon can't be drawn, drawing Classic: no luck" } && !s.scene->designActive(), "Classic");
    CHECK(s.source.wanted, "other seekbars may still draw it");
    s.session->settingsChanged();
    CHECK(s.lines().empty() && !s.scene->designActive(), "not tried again");
    s.choose("");
    s.choose("moon");
    CHECK(s.scene->designActive(), "until it is chosen anew");
    s.designs.failed("again");
    s.choose("sun");
    CHECK(s.scene->designActive(), "or another is");

    s.lines();
    s.designs.refusal = "too old";
    s.choose("moon");
    CHECK(s.lines() == Said{ "The moon can't be drawn on this PC, drawing Classic: too old" }, "no GPU for it");
    CHECK(!s.scene->designActive() && !s.source.wanted, "and no analysis");
    s.session->settingsChanged();
    CHECK(s.lines().empty(), "said once");
}

void testTime() {
    TEST_CASE("the time it is told");
    Designed s;
    s.playWhole();
    s.source.position = 10.0;
    s.session->checkPosition();
    CHECK(s.designs.position == 10.0 && s.scene->position() == 10.0 / 60.0, "at every check");
    s.window.sight = false;
    s.source.position = 12.0;
    s.session->checkPosition();
    CHECK(s.designs.position == 12.0 && s.scene->position() == 10.0 / 60.0, "out of sight too");
    s.window.sight = true;
    s.clock->advance(Millis(500));
    s.session->willSeek(30.0);
    CHECK(s.told() == Said{ "seek 12.50 30.00" }, "a click, from where it is by now");
    s.session->seeked(40.0);
    CHECK(s.told() == Said{ "seek 12.50 40.00" } && s.scene->position() == 40.0 / 60.0, "a seek by others");
    s.session->seeked(40.05);
    CHECK(s.told() == Said{ "jump 40.05" }, "one that shows already");
    s.clock->advance(std::chrono::minutes(5));
    s.session->willSeek(1.0);
    CHECK(s.told() == Said{ "seek 60.00 1.00" }, "never beyond the end");
    s.source.now = 20.0;
    s.session->paused(true);
    CHECK(!s.designs.plays && s.designs.position == 20.0, "a pause");
    s.clock->advance(std::chrono::seconds(9));
    s.session->willSeek(1.0);
    CHECK(s.told() == Said{ "seek 20.00 1.00" }, "time stands still in it");

    // A click on the scene
    s.scene->press({ { 300, 60 }, 0 });
    CHECK(s.told() == Said{ "seek 20.00 30.00" } && s.view.seeks == std::vector{ 30.0 }, "told before the player");
    s.scene->drag({ 700, 60 });
    CHECK(s.told() == (Said{ "no mouse", "seek 20.00 60.00" }), "and the mouse went off its edge");
    s.scene->release();
    s.scene->pointerEntered({ 5, 6 });
    s.scene->pointerLeft();
    CHECK(s.told() == (Said{ "mouse 5.00,6.00", "no mouse" }), "in and out");
}

void testChecks() {
    TEST_CASE("slower checks");
    Designed s;
    s.play();
    CHECK(s.window.checks && s.window.slow, "it runs a clock of its own");
    s.change(kKeyCursorTime, 1);
    CHECK(!s.window.slow, "but the time chip moves with every frame");
    s.change(kKeyCursorTime, 0);
    CHECK(s.window.slow, "gone");
    s.change(kKeyControlsMode, ControlsMixer);
    CHECK(!s.window.slow, "the mixer's loops need them quick");
    s.change(kKeyControlsMode, ControlsNone);
    s.choose("");
    CHECK(s.window.checks && !s.window.slow, "and so does Classic");
}

void testStops() {
    TEST_CASE("between tracks");
    Designed s;
    s.playWhole();
    s.source.track = false;
    s.session->stopped(true);
    CHECK(s.scene->designActive() && s.scene->designWaiting() && s.designs.shown && !s.designs.features, "its background until the next one");
    CHECK(s.told() == Said{ "silence" }, "without sound");
    s.executor->advance(Millis(999));
    CHECK(s.scene->designActive(), "for a second");
    s.executor->advance(Millis(1));
    CHECK(!s.scene->designActive() && !s.designs.shown && s.designs.there, "it didn't come");
    s.executor->advance(Millis(9999));
    CHECK(s.designs.there, "the view stays a little longer");
    s.executor->advance(Millis(1));
    CHECK(s.told() == Said{ "close" }, "then goes");

    s.playWhole();
    s.source.track = false;
    s.session->stopped();
    CHECK(!s.scene->designActive(), "a stop shows Classic at once");
    s.executor->advance(std::chrono::seconds(5));
    s.told();
    s.play();
    s.executor->advance(std::chrono::seconds(20));
    CHECK(s.told().empty() && s.designs.there && s.scene->designActive(), "the same view for a track that follows soon");
}

void testGrid() {
    TEST_CASE("the beat grid");
    Designed s;
    s.playWhole();
    CHECK(s.designs.grid == "0.00 0.00", "the analysis' own tempo");
    s.source.grid = GridState::Ready;
    s.session->gridReady();
    CHECK(s.designs.grid.starts_with("128.0") && !s.scene->phraseGrid(), "BPM Analyzer's, though nobody else wants it");
    CHECK(s.said().empty(), "none is asked for");
    s.change(kKeyPhraseMarkers, 1);
    CHECK(s.scene->phraseGrid() && s.designs.grid.starts_with("128.0"), "the shown one");
}

void testQuit() {
    TEST_CASE("quitting");
    Designed s;
    s.playWhole();
    s.session->quit();
    CHECK(s.told() == Said{ "shutdown" }, "at once");
    s.source.track = false;
    s.session->stopped(true);
    CHECK(!s.scene->designActive(), "no waiting for a next track");
    s.session->settingsChanged();
    s.executor->advance(std::chrono::minutes(1));
    CHECK(s.told() == Said{ "silence" }, "nor anything after it");
    s.session.reset();
    CHECK(s.told() == Said{ "close" } && !s.designs.failed, "the end");
}

void testScene() {
    TEST_CASE("what the scene draws over it");
    Designed s({ { kKeyTimeRuler, 1 }, { kKeyLevelScale, 1 }, { kKeyControlsMode, ControlsAnalytics }, { kKeyHoverReadout, 1 },
                 { kKeyTextSize, 10 }, { kKeyGlassBackground, 1 } });
    s.play();
    s.session->waveform(&s.data);
    s.session->seeked(30.0);
    CHECK(!s.scene->opaque(), "it shows through");
    CHECK(s.scene->waveformRect().right() == 600.0, "no level scale");
    CHECK(s.scene->designRect() == (Rect{ 0, 22, 600, 98 }), "from the ruler to the top");
    FakeCanvas canvas = s.draw();
    CHECK(s.painter.drawn == 0 && s.painter.steps.empty(), "no waveform, no played part");
    CHECK(canvas.marks.front().shape.rect == (Rect{ 0, 0, 600, 22 }), "the ruler's strip, whatever the glass says");
    CHECK(canvas.find("Analyzing...") != nullptr, "waiting");
    s.session->features(someFeatures());
    CHECK(!s.draw().find("Analyzing..."), "no more");
    s.scene->pointerMoved({ 300, 60 });
    canvas = s.draw();
    CHECK(canvas.texts.size() > 5, canvas.words().c_str());
    CHECK(!s.scene->wheel({ .dy = 1.0 }, { 300, 60 }) && !s.scene->magnify(1.0, { 300, 60 }), "no zoom");

    TEST_CASE("the time chip over it");
    s.scene->pointerLeft();
    s.change(kKeyCursorTime, 1);
    canvas = s.draw();
    CHECK(canvas.find("0:30") != nullptr, canvas.words().c_str());
    s.view.redraws = 0;
    s.view.parts.clear();
    s.scene->moveDesignCursor(30.001 / 60.0);
    CHECK(s.view.parts.empty(), "hasn't moved");
    s.scene->moveDesignCursor(31.0 / 60.0);
    CHECK(s.view.parts.size() == 2 && s.view.redraws == 0 && s.view.parts[0].w < 60, "only the old and the new place");
    canvas = s.draw();
    CHECK(canvas.find("0:31") != nullptr, "drawn there");
    s.change(kKeyCursorTime, 0);
    s.view.parts.clear();
    s.scene->moveDesignCursor(0.9);
    CHECK(s.view.parts.empty() && s.scene->position() == 0.9, "nothing of it to redraw");

    TEST_CASE("Classic is back");
    s.choose("");
    (void)s.draw();
    CHECK(s.painter.drawn == 1 && s.painter.steps.size() == 1, "all of it");
    CHECK(s.scene->waveformRect().right() < 600.0, "with its scale");
}

}  // namespace

int main() {
    testShown();
    testNoFeatures();
    testFailures();
    testTime();
    testChecks();
    testStops();
    testGrid();
    testQuit();
    testScene();
    return testsupport::summarize("SeekbarDesignTests");
}
