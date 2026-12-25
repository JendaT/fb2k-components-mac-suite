//
//  OverlayModelTests.cpp
//  foo_wave_seekbar_mac
//
//  The scales, markers, chip, badges, readout and bar: what they say and
//  where they are, with text as wide as its characters times six and twelve
//  high. How they look is in the Mac's ViewReferenceTests.
//

#include "PictureFakes.h"
#include "wave_seekbar/OverlayModel.h"
#include "wave_seekbar/SeekbarSettings.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;

namespace {

constexpr double kAlertRgb = 0xF0603F, kLoopRgb = 0x35C27A;

// 400 x 120 points, a second is ten wide
struct Stage {
    FakeCanvas canvas;
    FakePainter painter;
    std::shared_ptr<FixedTextMeasurer> text = std::make_shared<FixedTextMeasurer>(6, 12);
    TextSizes sizes{ text };
    theme::Tokens tokens = theme::deriveTokens({ 0.9f, 0.6f, 0.2f }, { 0, 0, 0 });
    overlay::Frame f{ canvas, sizes, tokens, { 0, 0, 448, 120 }, { 0, 30, 400, 82 }, { 0, 22, 400, 98 }, 2.0, {}, 40.0 };
};

std::string joined(const std::vector<ColouredText> &line) {
    std::string out;
    for (const ColouredText &part : line) out += part.text;
    return out;
}
std::string joined(const overlay::TextLine &line) {
    std::string out;
    for (const overlay::TextRun &part : line) out += part.text;
    return out;
}

struct Lines final : Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

void testScales() {
    TEST_CASE("scales");
    Stage s;
    overlay::drawRuler(s.f, 22);
    CHECK(s.canvas.words() == "0:00|0:15|0:30|", s.canvas.words().c_str());
    CHECK(s.canvas.texts[0].at == (Point{ 3, 4 }), "beside its tick, under the border");
    Stage none;
    none.f.duration = 0.0;
    overlay::drawRuler(none.f, 22);
    CHECK(none.canvas.texts.empty() && none.canvas.marks.size() == 1, "only the border without a track");
    Stage zoomed;
    zoomed.f.zoom = { .zoom = 8.0, .start = 0.5 };
    overlay::drawRuler(zoomed.f, 22);
    CHECK(zoomed.canvas.texts.front().text == "0:20", zoomed.canvas.words().c_str());

    Stage layered;
    overlay::drawLevelScale(layered.f, StyleLayered, 1, false);
    CHECK(layered.canvas.words() == "0|−12|−24|−∞|−24|−12|0|dBFS|", layered.canvas.words().c_str());
    Stage lanes;
    overlay::drawLevelScale(lanes.f, StyleTwoTone, 2, false);
    CHECK(lanes.canvas.words().ends_with("L|R|") && !lanes.canvas.find("dBFS"), lanes.canvas.words().c_str());
    CHECK(lanes.canvas.find("L")->at.y > lanes.canvas.find("R")->at.y, "L on top");
    Stage split;
    overlay::drawLevelScale(split.f, StyleTwoTone, 1, true);
    CHECK(split.canvas.words() == "0|−6|−∞|−6|0|L|R|", split.canvas.words().c_str());
    double last = INFINITY;
    for (std::size_t i = 0; i < 5; ++i) {
        CHECK(split.canvas.texts[i].at.y + 12 <= last && split.canvas.texts[i].at.y >= 22, "below the one before, in the view");
        last = split.canvas.texts[i].at.y;
    }

    Stage guides;
    overlay::drawGuides(guides.f, StyleSolid, 2, true);
    CHECK(guides.canvas.marks.empty(), "Classic has no guides");
    overlay::drawGuides(guides.f, StyleTwoTone, 2, true);
    CHECK(guides.canvas.marks.size() == 1 && guides.canvas.marks[0].shape.path.size() == 4, "Simple: the centre lines");
    overlay::drawGuides(guides.f, StyleLayered, 1, true);
    CHECK(guides.canvas.marks.size() == 3 && guides.canvas.marks[1].shape.path.size() == 8, "Layered: four level lines too");
    overlay::drawGuides(guides.f, StyleLayered, 1, false);
    CHECK(guides.canvas.marks.size() == 4, "not without a waveform");
    overlay::drawPlaceholder(guides.f, *guides.text, true);
    overlay::drawPlaceholder(guides.f, *guides.text, false);
    CHECK(guides.canvas.words() == "Analyzing...|No waveform|", "in place of it");
    CHECK(guides.canvas.texts[0].at == (Point{ 200 - 36, 71 - 6 }), "centred");
}

void testCursor() {
    TEST_CASE("cursor");
    Stage s;
    CHECK(overlay::cursorX(s.f, 0.5) == 200.25, "on the middle of a pixel");
    CHECK(overlay::cursorX(s.f, 1.0) == 399.75, "on the last one at the end");
    s.f.zoom = { .zoom = 2.0, .start = 0.5 };
    CHECK(!overlay::cursorX(s.f, 0.4) && overlay::cursorX(s.f, 0.75) == 200.25, "zoomed in");

    overlay::drawChip(s.f, "0:30", 200);
    CHECK(s.canvas.marks[0].shape.rect == (Rect{ 204, 101, 32, 15 }) && s.canvas.texts[0].at == (Point{ 208, 102.5 }), "right of the line, at the top");
    overlay::drawChip(s.f, "0:30", 380);
    CHECK(s.canvas.marks[1].shape.rect.x == 344, "left of it at the edge");
    s.f.cursor.h = 22;
    overlay::drawChip(s.f, "0:30", 200);
    CHECK(s.canvas.marks.size() == 2, "none in a view too low");

    Stage snap;
    overlay::drawSnapLine(snap.f, 10.123);
    CHECK(snap.canvas.marks[0].shape.rect == (Rect{ 101, 22, 1, 98 }) && snap.canvas.texts[0].text == "0:10.12", "the beat and its time");
    overlay::drawSnapLine(snap.f, NAN);
    overlay::drawSnapLine(snap.f, 41);
    CHECK(snap.canvas.texts.size() == 1, "no beat in view");
}

void testMarks() {
    TEST_CASE("marks");
    Stage s;
    const WaveformData data = track();
    overlay::drawClipMarkers(s.f, data, 0.67, s.painter);
    CHECK(s.painter.ticks.size() == 2 && s.painter.ticks[0] == (Rect{ 99, 115, 2, 5 }) && s.painter.ticks[1].x == 199, "one a pixel, on the top edge");
    CHECK(hexOf({ s.painter.tickColour }) == kAlertRgb && s.painter.tickColour.value.a == 0.67, "their colour");
    s.painter.ticks.clear();
    s.f.zoom = { .zoom = 4.0, .start = 0.7 };
    overlay::drawClipMarkers(s.f, data, 0.67, s.painter);
    CHECK(s.painter.ticks.empty(), "none in the part shown");

    Stage l;
    overlay::drawLoop(l.f, { 10.0, 12.0 });
    const auto loop = l.canvas.fills(kLoopRgb);
    CHECK(loop.size() == 3 && loop[0] == (Rect{ 100, 22, 20, 98 }) && loop[1].x == 100 && loop[2].x == 119, "the range and its edges");
    l.canvas.marks.clear();
    l.f.zoom = { .zoom = 4.0, .start = 0.26 };
    overlay::drawLoop(l.f, { 10.0, 12.0 });
    CHECK(l.canvas.fills(kLoopRgb).size() == 2 && l.canvas.fills(kLoopRgb)[0].x == 0, "its start out of view");
    l.canvas.marks.clear();
    l.f.zoom = { .zoom = 4.0, .start = 0.02 };
    overlay::drawLoop(l.f, { 10.0, 12.0 });
    const auto cut = l.canvas.fills(kLoopRgb);
    CHECK(cut.size() == 2 && cut[0].right() == 400 && cut[1].x == cut[0].x, "its end out of view: no edge there");
    l.canvas.marks.clear();
    l.f.zoom = { .zoom = 4.0, .start = 0.26 };
    overlay::drawLoop(l.f, { 1.0, 2.0 });
    CHECK(l.canvas.marks.empty(), "all of it out of view");
}

PhraseGrid gridWith(const std::vector<int> &offsets) {
    PhraseGrid g;
    g.summary.bpm = 120.0;
    g.summary.anchor_seconds = 0.0;
    g.summary.tempo_strength = 0.9f;
    g.summary.bar_phase = 0;
    g.summary.phrase_phase_bars = -1;
    for (const int ms : offsets) for (int i = 0; i < 4; ++i) g.bars.push_back({ static_cast<std::int8_t>(ms), 4, static_cast<std::uint8_t>(jl_pulse_unit), 0 });
    return g;
}

void testPhrases() {
    TEST_CASE("phrases");
    Stage s;
    Lines log;
    overlay::PhraseLayer layer;
    layer.draw(s.f, log);
    layer.draw(s.f, log);
    layer.configure(true, 16, true, false);
    layer.draw(s.f, log);
    CHECK(log.lines == (std::vector<std::string>{ "Phrase markers: none drawn (switched off)", "Phrase markers: none drawn (no beat grid in the view)" }), "each reason once");
    const PhraseGrid grid = gridWith({ 0, 0, 120, 0, 0 });
    layer.setGrid(&grid);
    CHECK(layer.summary().empty(), "nothing to say before they are drawn");
    log.lines.clear();
    layer.draw(s.f, log);
    layer.draw(s.f, log);
    CHECK(log.lines.size() == 1 && log.lines[0] == "Phrase markers: 5 every 16 beats, 5 in view, 400 pt wide, 0.0000000 s first, 20 bars", log.lines[0].c_str());
    CHECK(s.canvas.fills(kAlertRgb).size() == 2, "a tick for the broken one, in each frame");
    CHECK(joined(layer.lineAt(83)) == "Phrase 2 · bar 5 · 0 ms", joined(layer.lineAt(83)).c_str());
    CHECK(joined(layer.lineAt(160)) == "Phrase 3 · bar 9 · +120 ms" && layer.lineAt(160)[1].rgb == 0xF0603F, joined(layer.lineAt(160)).c_str());
    CHECK(layer.lineAt(120).empty(), "between markers");
    CHECK(joined(layer.summary()) == "  Grid 120.00 BPM · 80% locked", joined(layer.summary()).c_str());
    layer.configure(true, 16, false, false);
    s.canvas.marks.clear();
    layer.draw(s.f, log);
    CHECK(s.canvas.fills(kAlertRgb).empty() && layer.lineAt(160)[1].rgb == 0xF2E9D6, "plain with the colours off");
    layer.configure(true, 16, true, false);
    s.f.wave.w = s.f.cursor.w = 20;
    layer.draw(s.f, log);
    CHECK(layer.beatsAsked() == 16 && layer.beatsDrawn() == 32, "fewer where they would crowd");
    layer.setGrid(nullptr);
    CHECK(layer.lineAt(0).empty() && layer.summary().empty(), "another track");
}

void testPhrasesFollowing() {
    TEST_CASE("phrases of a new grid");
    Stage s;
    Lines log;
    PhraseGrid grid = gridWith({ 0, 0, 0, 0, 0 });
    // From 20 s on 150 BPM
    jl_grid_section late{};
    late.start_seconds = late.anchor_seconds = 20.0;
    late.bpm = 150.0;
    late.phrase_phase_bars = -1;
    late.first_bar = 10;
    late.bar_count = 12;
    grid.sections = { jl_master_section(grid.summary, 10), late };
    grid.sectionBars.assign(22, grid.bars[0]);
    overlay::PhraseLayer layer;
    layer.setGrid(&grid);
    layer.configure(true, 16, true, false);
    layer.draw(s.f, log);
    CHECK(joined(layer.lineAt(240)).starts_with("Phrase 4 ") && layer.lineAt(264).empty(), "on the master");
    CHECK(joined(layer.summary()) == "  Grid 120.00 BPM · 100% locked", joined(layer.summary()).c_str());
    layer.configure(true, 16, true, true);      // nothing else has changed
    layer.draw(s.f, log);
    CHECK(joined(layer.lineAt(264)).starts_with("Phrase 2 ") && layer.lineAt(240).empty(), joined(layer.lineAt(264)).c_str());
    CHECK(joined(layer.summary()) == "  Grid 120.00 BPM · 2 grids · 100% locked", joined(layer.summary()).c_str());
}

void testSummary() {
    TEST_CASE("summary");
    Stage s;
    LoudnessSummary loud{ -12.4f, 5.9f, 0.4f, 0.0f, 2 };
    s.f.wave.w = 700;
    overlay::drawSummary(s.f, loud, {}, 700, s.painter);
    CHECK(joined(s.painter.texts[0]) == "I −12.4 LUFS  LRA 5.9 LU  TP +0.4 dBTP  PLR 12.8  2 clips", joined(s.painter.texts[0]).c_str());
    CHECK(hexOf({ s.painter.texts[0][5].colour }) == kAlertRgb && hexOf({ s.painter.texts[0].back().colour }) == kAlertRgb, "over full scale");
    loud.truePeak = -0.4f;
    loud.clipRuns = 1;
    overlay::drawSummary(s.f, loud, { { "  Grid", 0x9A907D } }, 700, s.painter);
    CHECK(joined(s.painter.texts[1]).ends_with("1 clip  Grid") && hexOf({ s.painter.texts[1][5].colour }) != kAlertRgb, "one clip, then the grid");
    overlay::drawSummary(s.f, loud, {}, 200, s.painter);
    CHECK(s.painter.texts.size() == 2, "none without the room");
}

analysis::Columns columns() {
    WaveformData data = track();
    return analysis::aggregateColumns(data, 800, 0.0, 1.0, nullptr);
}

void testReadout() {
    TEST_CASE("readout");
    const analysis::Columns cols = columns();
    const auto draw = [&](Stage &s, const overlay::Readout &r) {
        overlay::drawReadout(s.f, r, s.painter);
        const auto &marks = s.canvas.marks;
        return marks.size() > 1 ? marks[1].shape.rect : Rect{};
    };
    overlay::Readout r;
    r.mouseX = 100;
    r.columns = &cols;
    r.column = 200;
    Stage s;
    const Rect box = draw(s, r);
    CHECK(s.canvas.marks[0].stroke.dash.size() == 2, "a dashed line");
    CHECK(s.canvas.find("0:10.0") && s.canvas.find("click to seek") && s.canvas.find("LUFS-S") && s.canvas.find("Hi 33 %"), s.canvas.words().c_str());
    CHECK(s.canvas.find("−6.0 dBFS"), "the peak");
    CHECK(box.x > 100 && box.w == 185, "right of the mouse");
    CHECK(box.bottom() == 115.0, "in the middle of a view that is hardly higher");

    r.phrase = { { "Phrase 2", 0x9A907D } };
    r.phraseBeats = 64;
    Stage p;
    (void)draw(p, r);
    CHECK(p.painter.texts.size() == 1 && p.canvas.find("every 64 beats") && !p.canvas.find("Mid 33"), "a phrase takes the bands' room here");
    r.phrase.clear();

    r.position = ReadoutTopRight;
    Stage t;
    CHECK(draw(t, r).right() == 393.5, "at the right edge");
    r.position = ReadoutBottomRight;
    Stage b;
    b.f.bounds.h = 300;
    b.f.wave.h = 262;
    CHECK(draw(b, r).y == 36.5, "at the bottom");
    r.overBadges = true;
    Stage o;
    o.f.bounds.h = 300;
    o.f.wave.h = 262;
    CHECK(draw(o, r).y == 60.5, "above the badges");

    r.position = ReadoutFollowsMouse;
    Stage low;
    low.f.bounds.h = 60;
    (void)draw(low, r);
    CHECK(low.canvas.find("Peak") && !low.canvas.find("Crest"), low.canvas.words().c_str());
    Stage tiny;
    tiny.f.bounds.h = 20;
    CHECK(draw(tiny, r) == Rect{}, "only the line");
    r.column = -1;
    Stage beyond;
    CHECK(draw(beyond, r) == Rect{}, "beyond the track");
}

void testBarAndMenus() {
    TEST_CASE("bar and menus");
    Stage s;
    const Bar bar = barFor(s.f.wave, true, 4, s.painter.cogSize(11), s.sizes);
    overlay::BarState state;
    overlay::drawBar(s.f, bar, state, s.painter);
    CHECK(s.canvas.texts.size() == bar.segments.size() - 1 && s.painter.cogs == 1, "each title and the cog");
    CHECK(hexOf(s.canvas.find("Snap")->paint) == 0x9A907D, "quiet");
    state = { bar.segments[1].rect.centre(), false, true, true };
    s.canvas.texts.clear();
    overlay::drawBar(s.f, bar, state, s.painter);
    CHECK(hexOf(s.canvas.find("Loop")->paint) == kLoopRgb && s.canvas.find("Loop")->font.weight == 600, "looping");
    CHECK(hexOf(s.canvas.find("Snap")->paint) == 0x0000FF, "snapping, in the accent");
    CHECK(hexOf(s.canvas.find("‹16")->paint) == 0xF2E9D6, "lit under the mouse");
    const std::size_t before = s.canvas.marks.size();
    overlay::drawBar(s.f, {}, state, s.painter);
    CHECK(s.canvas.marks.size() == before, "no bar");
    overlay::drawZoomButton(s.f, { 10, 40, 72, 18 }, false);
    CHECK(s.canvas.find("Reset zoom")->at == (Point{ 16, 43 }), "Reset zoom");

    const auto controls = overlay::controlsMenu(ControlsAnalytics, false, FollowCentre, true);
    std::string all;
    for (const MenuItem &i : controls) all += (i.checked ? "*" : i.enabled ? "" : "-") + i.title + "|";
    CHECK(all == "-Controls|No Controls|-Mixer: Needs BPM Analyzer|*Analytics: Loudness and Readout||-Zoomed In|Don't Follow the Cursor|"
                 "Follow the Cursor|*Keep the Cursor Centred|", all.c_str());
    CHECK(controls[4].kind == MenuItem::Kind::Separator && controls[8].id == overlay::kFollowItems + FollowCentre && controls[3].id == ControlsAnalytics, "ids");
    CHECK(overlay::controlsMenu(0, true, 0, false)[2].title == "Mixer: Beat Jumps and Loops" && !overlay::controlsMenu(0, true, 0, false)[7].enabled, "no zoom, no following");
    const auto sizes = overlay::sizeMenu(4);
    CHECK(sizes.size() == 6 && sizes[0].title == "1 beat" && sizes[2].title == "4 beats" && sizes[2].checked && sizes[5].id == 32, "sizes");
    CHECK(overlay::spokenPosition(0.5, 41) == "20 of 41 seconds" && overlay::spokenPosition(0.5, 0) == "No track loaded", "spoken");
}

}  // namespace

int main() {
    testScales();
    testCursor();
    testMarks();
    testPhrases();
    testPhrasesFollowing();
    testSummary();
    testReadout();
    testBarAndMenus();
    return testsupport::summarize("OverlayModelTests");
}
