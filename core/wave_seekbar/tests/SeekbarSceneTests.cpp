//
//  SeekbarSceneTests.cpp
//  foo_wave_seekbar_mac
//
//  The seekbar as a user meets it, without a platform: what a frame has in
//  it, clicks, the wheel, the bar and its menus, and what the settings
//  change. The mixer's own behaviour is in MixerControllerTests, the pictures
//  and many more clicks in the Mac's ViewReferenceTests and ViewInputTests.
//

#include "PictureFakes.h"
#include "wave_seekbar/SeekbarScene.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;

namespace {

struct NoDeck final : MixerDeck {
    bool running() override { return false; }
    uint64_t armSeek(double, const LoopAction *, double) override { return 0; }
    uint64_t act(const LoopAction &) override { return 0; }
    void sync(uint64_t, double) override {}
    LoopStatus status() override { return {}; }
    double playedSinceSeek() override { return NAN; }
    void releaseClock() override {}
    void setLowLatency(const void *, bool) override {}
    void setReserve(const void *, double, double) override {}
    void clearReserve(const void *) override {}
    int outputBufferMs() override { return 100; }
};

struct Lines final : Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

struct FakeHost final : SceneHost {
    Rect view{ 0, 0, 600, 120 };
    double time = 100.0;
    bool night = true, live = false, alt = false;
    int redraws = 0, stored = 0;
    std::vector<double> seeks;
    std::vector<bool> grabs;
    std::vector<MenuItem> menu;
    Point corner;
    std::function<void()> reload = [] {};       // every seekbar reads them again
    std::function<void(const std::function<void(int)> &)> whileOpen = [](const auto &) {};

    Rect bounds() override { return view; }
    double scale() override { return 2.0; }
    Rect aligned(const Rect &r) override {
        const auto snap = [](double v) { return std::round(v * 2) / 2; };
        return { snap(r.x), snap(r.y), snap(r.right()) - snap(r.x), snap(r.bottom()) - snap(r.y) };
    }
    Size pixels(Size s) override { return { s.w * 2, s.h * 2 }; }
    bool resizing() override { return live; }
    bool dark() override { return night; }
    double now() override { return time; }
    void redraw() override { ++redraws; }
    double playbackTime() override { return NAN; }
    void seek(double seconds) override { seeks.push_back(seconds); }
    void settingsChanged() override { ++stored; reload(); }
    void showMenu(const std::vector<MenuItem> &items, Point at, std::function<void(int)> chosen) override {
        menu = items;
        corner = at;
        whileOpen(chosen);
    }
    void setGrabbing(bool on) override { grabs.push_back(on); }
    bool altHeld() override { return alt; }
};

struct Stage {
    WaveformData data = track();
    PhraseGrid grid;
    FakeHost host;
    FakePainter painter;
    NoDeck deck;
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    Services services;
    std::unique_ptr<SeekbarScene> scene;

    explicit Stage(const std::vector<std::pair<const char *, int>> &stored = {}) {
        const auto clock = std::make_shared<ManualClock>();
        services.clock = clock;
        services.executor = std::make_shared<ManualExecutor>(clock);
        services.settings = makeMemorySettings();
        services.text = std::make_shared<FixedTextMeasurer>(6, 12);
        services.log = log;
        set(kKeyLevelScale, 0);
        set(kKeyTextSize, 10);
        for (const auto &[key, value] : stored) set(key, value);
        // Loud and quiet in turn, so the effects have beats to show
        for (std::size_t i = 0; i < data.blockRms[0].size(); ++i) data.blockRms[0][i] = data.blockRms[1][i] = i % 50 < 10 ? 0.5f : 0.05f;
        scene = std::make_unique<SeekbarScene>(host, painter, deck, services);
        host.reload = [this] { if (scene) scene->reloadSettings(); };
        scene->setHaveBeatGrids(true);
        scene->setWaveform(&data);
        scene->setDuration(40.0);
        grid.summary.bpm = 120.0;
        grid.summary.tempo_strength = 0.9f;
        grid.bars.assign(20, { 0, 4, static_cast<std::uint8_t>(jl_pulse_unit), 0 });
    }
    void set(const char *key, int value) { services.settings->setInt(key, value); }
    int stored(const char *key) { return static_cast<int>(services.settings->getInt(key, -1)); }
    FakeCanvas draw() {
        FakeCanvas canvas;
        scene->draw(canvas);
        CHECK(canvas.open == 0, "clips and offsets are taken off");
        return canvas;
    }
    // Of the bar as drawn, by its title
    Point control(std::string_view title) {
        const FakeCanvas canvas = draw();
        const FakeCanvas::Text *t = canvas.find(title);
        CHECK(t != nullptr, std::string(title).c_str());
        return t ? Point{ t->at.x + 1, t->at.y + 1 } : Point{};
    }
    void click(Point at, unsigned modifiers = 0) {
        scene->press({ at, modifiers });
        scene->release();
    }
};

void testFrame() {
    TEST_CASE("a frame");
    Stage s({ { kKeyCursorTime, 1 }, { kKeyTimeRuler, 1 }, { kKeyLevelScale, 1 } });
    CHECK(s.scene->waveformRect() == (Rect{ 0, 30, 552, 82 }), "between the ruler and the gutter");
    FakeCanvas canvas = s.draw();
    CHECK(s.painter.drawn == 1 && s.painter.steps.empty(), "the waveform, nothing played yet");
    CHECK(canvas.marks[0].shape.rect == s.host.view, "the background first");
    CHECK(!canvas.find("0:21"), canvas.words().c_str());
    s.scene->setPosition(0.525);
    canvas = s.draw();
    CHECK(canvas.find("0:21") && s.painter.steps.size() == 1, "the cursor with its time, and the played part");
    CHECK(canvas.clips.back() == (Rect{ 0, 22, 552, 98 }), "over the margins");
    CHECK(s.painter.ticks.size() == 2, "clip markers");
    CHECK(s.painter.background == themeColour({ s.scene->colours().background }), "dimmed in the background's colour");

    s.scene->setWaveform(nullptr);
    s.scene->setAnalyzing(true);
    CHECK(s.draw().find("Analyzing...") && s.painter.drawn == 2, "no waveform");
    CHECK(s.scene->spokenValue() == "21 of 40 seconds", s.scene->spokenValue().c_str());
}

void testSeeThrough() {
    TEST_CASE("see-through");
    Stage s;
    CHECK(s.scene->opaque(), "a colour of its own");
    s.set(kKeyGlassBackground, 1);
    s.scene->reloadSettings();
    CHECK(!s.scene->opaque() && s.draw().marks.front().shape.rect != s.host.view, "glass");
    s.scene->setPosition(0.5);
    (void)s.draw();
    CHECK(s.painter.background.value == (Rgba{ 0, 0, 0, 1 }), "dimmed with black in the dark");
    s.host.night = false;
    (void)s.draw();
    CHECK(s.painter.background.value == (Rgba{ 1, 1, 1, 1 }), "with white in the light");
    s.services.settings->setInt(kKeyBgColorLight, 0xA0102030);
    s.scene->reloadColours();
    CHECK(s.draw().marks.front().shape.rect == s.host.view, "a translucent colour tints it");
    SlotPresentation shell;
    shell.transparent = true;
    s.scene->setPresentation(shell);
    CHECK(s.draw().marks.front().shape.rect != s.host.view, "but not in a host that shows through");
}

void testClicks() {
    TEST_CASE("clicks");
    Stage s({ { kKeyLevelScale, 1 } });
    s.click({ 138, 60 });
    CHECK(s.host.seeks == std::vector<double>{ 10.0 }, "to the time under the mouse");
    s.click({ 560, 60 });
    CHECK(s.host.seeks.size() == 1, "not on the level scale");
    s.scene->drag({ 100, 60 });
    CHECK(s.host.seeks.size() == 1, "no drag from there");
    s.scene->press({ { 138, 60 } });
    s.scene->drag({ 700, 60 });
    s.scene->drag({ -5, 60 });
    s.scene->release();
    s.scene->drag({ 100, 60 });
    CHECK(s.host.seeks == (std::vector<double>{ 10, 10, 40, 0 }), "a drag stays within the track and ends with the button");
    s.scene->setPosition(0.95);
    CHECK(s.scene->step(5) && s.scene->step(-5) && s.host.seeks[4] == 40.0, "steps for accessibility");
    CHECK_NEAR(s.host.seeks[5], 33.0, 1e-9, "back by five seconds");
    s.scene->setPosition(42.0 / 40);
    CHECK(s.scene->step(-5) && s.scene->step(5), "playback beyond the stored length");
    CHECK_NEAR(s.host.seeks[6], 37.0, 1e-9, "five seconds back from there");
    CHECK(s.host.seeks[7] == 40.0, "forward to the end");
    s.scene->setDuration(0);
    s.click({ 138, 60 });
    CHECK(!s.scene->step(5) && s.host.seeks.size() == 8, "no track");
}

void testZoom() {
    TEST_CASE("zoom");
    Stage s({ { kKeyZoomFollow, FollowCursor } });
    CHECK(s.scene->wheel({ .dy = 4 }, { 150, 60 }), "taken");
    CHECK_NEAR(s.scene->view().range().zoom, 2.0, 1e-9, "four notches");
    CHECK_NEAR(s.scene->view().range().positionAt(0.25), 0.25, 1e-9, "about the pointer");
    CHECK(s.scene->wheel({ .dy = 4, .momentum = true }, { 150, 60 }) && s.scene->view().range().zoom == 2.0, "momentum doesn't");
    CHECK(s.scene->wheel({ .dx = -30, .precise = true }, { 150, 60 }), "pans");
    CHECK_NEAR(s.scene->view().range().start, 0.15, 1e-9, "with the fingers");
    CHECK(s.scene->wheel({ .dx = 30, .precise = true }, { 150, 60 }), "and back");
    CHECK_NEAR(s.scene->view().range().start, 0.125, 1e-9, "above 0: the waveform to the right");
    CHECK(s.scene->wheel({ .dx = -3 }, { 150, 60 }), "three notches");
    CHECK_NEAR(s.scene->view().range().start, 0.15, 1e-9, "ten points each");
    CHECK(s.scene->magnify(std::log(2.0), { 0, 60 }), "pinched");
    CHECK_NEAR(s.scene->view().range().zoom, 4.0, 1e-9, "twice as far");

    const Point button = s.control("Reset zoom");
    const int stored = s.host.stored;
    s.click(button);
    CHECK(s.scene->view().range().zoom == 1.0 && s.host.seeks.empty(), "reset, no seek");
    CHECK(s.stored(kKeyZoomFollow) == FollowNone && s.host.stored == stored + 1, "and following with it");
    CHECK(!s.scene->wheel({ .dx = 30, .precise = true }, { 150, 60 }), "nothing to pan");
    SlotPresentation bar;
    bar.wheel = Wheel::Ignore;
    s.scene->setPresentation(bar);
    CHECK(!s.scene->wheel({ .dy = 4 }, { 150, 60 }) && s.scene->magnify(0.1, { 0, 0 }), "the wheel is the host's, a pinch isn't");
    s.set(kKeyZoomEnabled, 0);
    s.scene->reloadSettings();
    CHECK(!s.scene->magnify(1, { 0, 0 }) && s.scene->view().range().zoom == 1.0, "switched off");
    s.set(kKeyZoomEnabled, 1);
    s.scene->reloadSettings();
    CHECK(s.scene->magnify(1, { 0, 0 }) && s.scene->view().range().zoomed(), "and on");
    s.scene->setWaveform(&s.data);
    CHECK(s.scene->view().range().zoomed(), "the same track analysed further");
    s.scene->setWaveform(nullptr);
    CHECK(!s.scene->view().range().zoomed(), "another track");
}

void testFollowing() {
    TEST_CASE("following");
    Stage s({ { kKeyZoomFollow, FollowCentre } });
    s.scene->setPosition(0.5);
    (void)s.scene->wheel({ .dy = 8 }, { 0, 60 });
    CHECK_NEAR(s.scene->view().range().acrossOf(0.5), 0.5, 1e-3, "centred");
    (void)s.draw();
    CHECK(s.painter.width == 1200, "just the view right after a zoom");
    s.host.time += 1;
    s.scene->setPosition(0.6);
    (void)s.draw();
    CHECK(s.painter.width > 2400, "then more, to move without new masks");
    const int made = s.painter.masksMade;
    s.scene->setPosition(0.62);
    (void)s.draw();
    CHECK(s.painter.masksMade == made, "moved");

    s.set(kKeyZoomFollow, FollowNone);
    s.scene->reloadSettings();
    s.scene->setPosition(0.3);
    CHECK(s.scene->view().range().acrossOf(0.3) < 0.0, "left behind");
    s.set(kKeyZoomFollow, FollowCentre);
    s.scene->reloadSettings();
    CHECK_NEAR(s.scene->view().range().acrossOf(0.3), 0.5, 1e-3, "centred as soon as it is chosen");

    s.set(kKeyZoomFollow, FollowCursor);
    s.scene->reloadSettings();
    s.click({ 450, 60 });
    s.scene->setPosition(s.host.seeks.back() / 40.0);
    CHECK_NEAR(s.scene->view().range().acrossOf(s.scene->position()), 0.75, 1e-3, "stays where it was clicked");
}

void testTextSize() {
    TEST_CASE("text size");
    Stage s({ { kKeyTimeRuler, 1 } });
    CHECK(s.draw().find("0:00")->font.size == 10 && s.scene->waveformRect().y == 30, "10 pt");
    s.set(kKeyTextSize, 16);
    s.scene->reloadSettings();
    CHECK(s.draw().find("0:00")->font.size == 16 && s.scene->waveformRect().y == 43, "16 pt, the ruler higher with it");
}

// What makes the masks anew, beside a new size or zoom
void testRebuilds() {
    TEST_CASE("rebuilds");
    Stage s({ { kKeyWaveformStyle, StyleTwoTone }, { kKeyDisplayMode, ChannelsMono } });
    const auto made = [&] {
        const int before = s.painter.masksMade;
        (void)s.draw();
        return s.painter.masksMade > before;
    };
    CHECK(made() && !made(), "once");
    s.set(kKeyDisplayMode, ChannelsStereo);
    s.scene->reloadSettings();
    CHECK(made() && !made(), "two lanes");
    s.set(kKeyDisplayMode, ChannelsSplit);
    s.scene->reloadSettings();
    CHECK(made() && !made(), "split");

    WaveformDetail detail;
    detail.channelCount = 2;
    detail.sampleRate = 8000;
    detail.blockFrames = 40;
    detail.frames = 320000;
    for (int ch = 0; ch < 2; ++ch) {
        detail.blockMin[ch].assign(8000, -8000);
        detail.blockMax[ch].assign(8000, 8000);
        detail.blockRms[ch].assign(8000, 8000);
    }
    CHECK(detail.matches(s.data), "of this track");
    s.scene->setDetail(&detail);
    CHECK(made(), "fine detail");
    s.scene->setDetail(&detail);
    CHECK(!made(), "the same again");
}

void testBar() {
    TEST_CASE("the bar");
    Stage s({ { kKeyControlsMode, ControlsMixer }, { kKeySnapToBeat, 0 }, { kKeyBeatSize, 4 } });
    CHECK(!s.draw().find("Loop") && s.painter.cogs == 0, "only on hover");
    s.scene->pointerEntered({ 100, 60 });
    CHECK(!s.draw().find("Loop") && s.painter.cogs == 1, "the cog alone without a grid");
    s.scene->setPhraseGrid(&s.grid);
    s.scene->setPosition(0.25);
    s.click(s.control("‹16"));
    CHECK(s.host.seeks == std::vector<double>{ 2.0 }, "sixteen beats back");
    const Point loop = s.control("Loop");
    s.click({ s.control("Snap").x - 8, loop.y });
    CHECK(s.host.seeks.size() == 1, "nothing between the groups");
    s.click(s.control("Snap"));
    CHECK(s.scene->mixer().snap() && s.stored(kKeySnapToBeat) == 1, "Snap");
    s.scene->pointerMoved({ 155, 60 });
    CHECK(s.draw().find("0:10.50"), "shows the beat a click goes to");
    s.click({ 155, 60 });
    CHECK_NEAR(s.host.seeks.back(), 10.5, 1e-9, "and goes there");
    s.scene->press({ { 155, 60 } });
    s.scene->drag({ 200, 60 });
    CHECK(s.draw().find("0:13.50") && !s.draw().find("0:10.50"), "the line goes along with a drag");
    s.scene->drag({ 155, 60 });
    s.scene->release();
    // The grid goes and comes back while the mouse is down
    s.scene->setPhraseGrid(nullptr);
    s.scene->press({ { 300, 60 } });
    s.scene->setPhraseGrid(&s.grid);
    s.scene->drag({ 155, 60 });
    s.scene->release();
    CHECK(s.host.seeks[s.host.seeks.size() - 2] == 20.0 && s.host.seeks.back() == 10.5, "a new click knows nothing of the last drag's beat");

    s.click(loop);
    CHECK(s.scene->mixer().loop().active(), "loops");
    const BeatLoop was = s.scene->mixer().loop();
    const double middle = (was.start + was.end) / 2 * 15;
    s.scene->press({ { middle, 60 }, ModAlt });
    CHECK(s.scene->mixer().loopDragging() && s.host.grabs == std::vector<bool>{ true }, "taken with Option");
    s.scene->drag({ middle + 30, 60 });
    s.scene->release();
    CHECK(s.host.grabs.size() == 2 && !s.host.grabs[1], "let go");
    CHECK_NEAR(s.scene->mixer().loop().start, was.start + 2.0, 1e-9, "two seconds on");
    s.host.alt = true;
    s.click(s.control("16›"));
    CHECK_NEAR(s.scene->mixer().loop().start, was.start + 10.0, 1e-9, "Option with a jump moves it too");
}

void testMenus() {
    TEST_CASE("menus");
    Stage s({ { kKeyControlsMode, ControlsMixer }, { kKeyBeatSize, 4 } });
    s.scene->setPhraseGrid(&s.grid);
    s.scene->pointerEntered({ 100, 60 });
    s.host.whileOpen = [&](const auto &chosen) {
        s.scene->pointerLeft();
        CHECK(s.draw().find("Loop"), "the bar stays while its menu is open");
        chosen(16);
    };
    s.click(s.control("4▾"));
    CHECK(s.host.menu.size() == 6 && s.stored(kKeyBeatSize) == 16 && s.scene->mixer().beatSize() == 16, "a size");
    CHECK(!s.draw().find("Loop"), "gone with the menu");

    s.host.whileOpen = [](const auto &chosen) { chosen(ControlsAnalytics); };
    s.scene->perform({ .control = BarControl::Cog, .rect = { 500, 14, 23, 18 } });
    CHECK(s.stored(kKeyControlsMode) == ControlsAnalytics && s.host.corner == (Point{ 500, 32 }), "the controls, opened above the cog");
    s.host.whileOpen = [](const auto &chosen) { chosen(overlay::kFollowItems + FollowCentre); };
    s.scene->perform({ .control = BarControl::Cog });
    CHECK(s.stored(kKeyZoomFollow) == FollowCentre, "following");

    // Some platforms let a view go while its menu is open
    s.host.whileOpen = [&](const auto &chosen) {
        s.scene.reset();
        chosen(ControlsNone);
    };
    s.scene->perform({ .control = BarControl::Cog });
    CHECK(s.stored(kKeyControlsMode) == ControlsAnalytics, "nothing is done for a seekbar that went");
}

void testAnalytics() {
    TEST_CASE("analytics");
    Stage s({ { kKeyControlsMode, ControlsAnalytics } });
    const auto says = [&](std::string_view start) {
        return std::ranges::any_of(s.painter.texts, [&](const auto &line) { return line[0].text.starts_with(start); });
    };
    (void)s.draw();
    CHECK(!says("I "), "the summary on hover");
    s.scene->pointerEntered({ 150, 60 });
    CHECK(s.draw().find("0:10.0") && says("I "), "with the readout");
    s.painter.texts.clear();
    s.scene->pointerLeft();
    CHECK(!s.draw().find("0:10.0") && !says("I "), "gone with the pointer");
    s.set(kKeySummaryMode, SummaryAlways);
    s.scene->reloadSettings();
    (void)s.draw();
    CHECK(says("I "), "always");
}

void testChanges() {
    TEST_CASE("worth a frame");
    Stage s({ { kKeyCursorTime, 1 } });
    s.scene->setPosition(10.0 / 40);
    CHECK(!s.scene->changesAt(10.001) && s.scene->changesAt(10.1), "a quarter of a pixel");
    s.scene->setPosition(9.9999 / 40);
    CHECK(s.scene->changesAt(10.0001), "the chip's next second");
    s.set(kKeyCursorEffect, CursorEffectPulse);
    s.scene->reloadSettings();
    CHECK(s.scene->changesAt(s.scene->position() * 40), "an effect that moves by itself");
    s.set(kKeyPlayedDimming, 0);
    s.scene->reloadSettings();
    CHECK(!s.scene->changesAt(s.scene->position() * 40), "when it shows");
    s.scene->setDuration(0);
    CHECK(!s.scene->changesAt(1), "no track");
}

void testEffectsTrack() {
    TEST_CASE("effects and the track");
    Stage s({ { kKeyCursorEffect, CursorEffectParticles } });
    s.scene->setPosition(0.5);
    const auto sparks = [&] {
        s.painter.dotted.clear();
        (void)s.draw();
        std::size_t n = 0;
        for (const auto &batches : s.painter.dotted) for (const DotBatch &b : batches) n += b.dots.size();
        return n;
    };
    CHECK(sparks() > 0, "off its beats");
    for (auto &rms : s.data.blockRms) std::ranges::fill(rms, 0.0f);
    s.scene->setWaveform(&s.data);
    CHECK(sparks() == 0, "a silent track, even at the same address");
}

void testEffectsSections() {
    TEST_CASE("effects in a section");
    Stage s({ { kKeyCursorEffect, CursorEffectPulse }, { kKeyBpmSync, 1 }, { kKeyPlayedDimming, 100 }, { kKeyPhraseFollowGrid, 1 } });
    // From 20 s on 150 BPM instead of 120
    jl_grid_section late{};
    late.start_seconds = late.anchor_seconds = 20.0;
    late.bpm = 150.0;
    late.first_bar = 10;
    late.bar_count = 12;
    s.grid.sections = { jl_master_section(s.grid.summary, 10), late };
    s.grid.sectionBars.assign(22, s.grid.bars[0]);
    s.scene->setPhraseGrid(&s.grid);
    s.scene->setPlaying(true);
    s.scene->setPosition(20.2 / 40);
    (void)s.draw();
    CHECK_NEAR(s.painter.steps[0].alpha, 0.3, 1e-6, "between two of the section's beats");
    s.set(kKeyPhraseFollowGrid, 0);
    s.scene->reloadSettings();
    s.scene->setPosition(20.25 / 40);
    (void)s.draw();
    CHECK_NEAR(s.painter.steps[0].alpha, 0.3, 1e-6, "of the master's");
}

void testEffectsClock() {
    TEST_CASE("effects on the beat");
    Stage s({ { kKeyCursorEffect, CursorEffectPulse }, { kKeyBpmSync, 1 }, { kKeyPlayedDimming, 100 } });
    s.scene->setPhraseGrid(&s.grid);
    s.scene->setPlaying(true);
    s.scene->setPosition(10.5 / 40);
    (void)s.draw();
    CHECK_NEAR(s.painter.steps[0].alpha, 1.0, 1e-6, "brightest on a beat");
    s.scene->setPosition(10.75 / 40);
    (void)s.draw();
    CHECK_NEAR(s.painter.steps[0].alpha, 0.3, 1e-6, "darkest between two");
    s.set(kKeyCursorEffect, CursorEffectEarthcrusher);
    s.scene->reloadSettings();
    const auto canvas = s.draw();
    CHECK(s.painter.passes.size() == 3, "its own cursor");
    s.set(kKeyShadePlayedPortion, 0);
    s.scene->reloadSettings();
    s.painter.passes.clear();
    (void)s.draw();
    CHECK(s.painter.passes.empty(), "a plain one when the played part isn't dimmed");
}

}  // namespace

int main() {
    testFrame();
    testSeeThrough();
    testClicks();
    testZoom();
    testFollowing();
    testTextSize();
    testRebuilds();
    testBar();
    testMenus();
    testAnalytics();
    testChanges();
    testEffectsTrack();
    testEffectsSections();
    testEffectsClock();
    return testsupport::summarize("SeekbarSceneTests");
}
