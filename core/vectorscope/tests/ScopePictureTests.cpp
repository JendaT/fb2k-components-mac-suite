#include "common/tests/Check.h"
#include "common/Numbers.h"
#include "common/tests/Fakes.h"
#include "vectorscope/ScopePicture.h"

using namespace jl;
using namespace jl::vectorscope;

namespace {
std::string number(double v) { return num::significant(v, 6); }
std::string described(const Paint& p) {
    if (const auto* role = std::get_if<Role>(&p.source)) return (*role == Role::Red ? "red" : "role") + std::string(p.alpha == 1 ? "" : " " + num::fixed(p.alpha, 2));
    const Colour& c = std::get<Colour>(p.source);
    CHECK(c.space == ColourSpace::DisplayP3);
    CHECK_EQ(p.alpha, 1.0);
    return num::hex(Argb::from({c.value.r, c.value.g, c.value.b, 1}).value & 0xFFFFFF, 6) + (c.value.a == 1 ? "" : " " + num::fixed(c.value.a, 2));
}
std::string described(const Rect& r) { return number(r.x) + "," + number(r.y) + " " + number(r.w) + "x" + number(r.h); }

// One line for each call
struct Recorder final : Canvas {
    std::vector<std::string> lines;
    void fill(const Shape& s, const Paint& p, const Shadow* shadow) override {
        CHECK(s.kind == Shape::Kind::Rect && !shadow);
        lines.push_back("fill " + described(s.rect) + " " + described(p));
    }
    void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow*) override {
        CHECK(s.kind == Shape::Kind::Path);
        CHECK_EQ(how.width, 1.0);
        std::string line = how.dash.empty() ? "stroke" : "dashed";
        for (const PathSegment& part : s.path) {
            if (part.kind == PathSegment::Kind::Close) line += " z";
            else line += (part.kind == PathSegment::Kind::Move ? " M" : " L") + number(part.a.x) + "," + number(part.a.y);
        }
        lines.push_back(line + " " + described(p));
    }
    void text(std::string_view s, Point corner, const Font& font, const Paint& p) override {
        CHECK((font == Font{.size = 9, .weight = 400, .fixedDigits = true}));
        lines.push_back("text " + std::string(s) + " " + number(corner.x) + "," + number(corner.y) + " " + described(p));
    }
    void gradient(const Gradient&) override { CHECK(false); }
    void pushClip(const Shape&) override { CHECK(false); }
    void pushOffset(Point) override { CHECK(false); }
    void pop() override { CHECK(false); }

    std::size_t count(std::string_view start) const { return static_cast<std::size_t>(std::ranges::count_if(lines, [&](const std::string& l) { return l.starts_with(start); })); }
    bool has(std::string_view line) const {
        if (std::ranges::find(lines, line) != lines.end()) return true;
        for (const std::string& l : lines) std::printf("  %s\n", l.c_str());
        return false;
    }
};

ScopeSettings plain() {
    ScopeSettings s;
    s.colours = ColorModeDark;
    s.dark = {0x80102030, 0xC0405060, 0x40708090, {0x20A0A0A0, 0xFFB0B0B0, 0xFFC0C0C0}};
    s.gridOpacity = 50;
    return s;
}
std::vector<float> block(float right) {
    std::vector<float> lr;
    for (int i = 0; i < 1000; ++i) lr.insert(lr.end(), {i % 2 ? 0.5f : -0.5f, i % 2 ? 0.5f * right : -0.5f * right});
    return lr;
}
void play(ScopeEngine& e, float right, int steps) { for (int i = 0; i < steps; ++i) e.step(block(right), 48000, 1.0 / 48); }

Recorder drawn(const ScopeEngine& e, std::optional<Rect> dirty = {}) {
    Recorder r;
    ScopePicture picture(std::make_shared<FixedTextMeasurer>(5, 10));
    picture.draw(r, e, false, dirty ? *dirty : Rect{0, 0, e.size().w, e.size().h});
    if (!dirty || intersects(*dirty, e.layout().meter)) picture.drawBars(r, e, false);
    return r;
}
ScopeEngine sized(const ScopeSettings& s, double w, double h) {
    ScopeEngine e;
    e.applySettings(s);
    e.resize({w, h}, 1);
    return e;
}
}

TEST(diamond) {
    ScopeSettings s = plain();
    s.showCorrelation = false;
    const Recorder r = drawn(sized(s, 140, 140));                  // letters fit: a plot of 100 at 20
    CHECK_EQ(r.lines.size(), 8u);
    CHECK(r.has("fill 0,0 140x140 405060 0.75"));
    CHECK(r.has("stroke M70,120 L120,70 L70,20 L20,70 z M70.5,20 L70.5,120 M20,70.5 L120,70.5 M45,95 L95,45 M95,95 L45,45 708090 0.50"));
    CHECK(r.has("dashed M70,95 L95,70 L70,45 L45,70 z 708090 0.50"));
    CHECK(r.has("text M 67.5,122 708090 0.70"));
    CHECK(r.has("text S 10.5,65 708090 0.70"));
    CHECK(r.has("text S 124.5,65 708090 0.70"));
    CHECK(r.has("text L 35.5,97 708090 0.70"));
    CHECK(r.has("text R 99.5,97 708090 0.70"));
}

TEST(squareWithTwoGuides) {
    ScopeSettings s = plain();
    s.showCorrelation = false;
    s.lissajous = true;
    const Recorder r = drawn(sized(s, 200, 200));                  // 160 at 20
    CHECK(r.has("stroke M20.5,20.5 L179.5,20.5 L179.5,179.5 L20.5,179.5 z M100.5,20 L100.5,180 M20,100.5 L180,100.5 M20,180 L180,20 M180,180 L20,20 708090 0.50"));
    CHECK(r.has("dashed M60.5,60.5 L139.5,60.5 L139.5,139.5 L60.5,139.5 z M80.5,80.5 L119.5,80.5 L119.5,119.5 L80.5,119.5 z 708090 0.50"));
    CHECK(r.has("text L 184.5,95 708090 0.70"));
    CHECK(r.has("text R 97.5,182 708090 0.70"));
    CHECK(r.has("text M 184.5,182 708090 0.70"));
    CHECK(r.has("text S 10.5,182 708090 0.70"));
}

TEST(lettersAreStrongerUpToFull) {
    ScopeSettings s = plain();
    s.showCorrelation = false;
    s.gridOpacity = 90;
    CHECK(drawn(sized(s, 140, 140)).has("text M 67.5,122 708090"));
    s.gridOpacity = 0;
    CHECK(drawn(sized(s, 140, 140)).has("text M 67.5,122 708090 0.00"));
}

TEST(whatIsSwitchedOff) {
    ScopeSettings s = plain();
    s.showCorrelation = s.showGrid = s.showLabels = false;
    CHECK_EQ(drawn(sized(s, 140, 140)).lines.size(), 1u);
    s.glass = true;
    CHECK_EQ(drawn(sized(s, 140, 140)).lines.size(), 0u);
    s.glass = false;
    CHECK_EQ(drawn(sized(s, 10, 10)).lines.size(), 1u);
}

TEST(silentBarsBelow) {
    ScopeSettings s = plain();
    s.showGrid = false;
    s.meterPosition = scope_layout::MeterBottom;
    s.barThickness = 6;
    const ScopeEngine e = sized(s, 240, 240);
    const Recorder r = drawn(e, e.layout().meter);
    const Rect t = e.layout().track[0];
    CHECK_EQ(r.count("fill"), 1u + 3 * 2);                         // background, tracks, centre ticks
    CHECK(r.has("fill " + described(t) + " 708090 0.30"));
    CHECK(r.has("fill 119.5," + number(t.y - 1) + " 1x8 708090 0.90"));
    CHECK_EQ(r.count("text --"), 3u);
    CHECK(r.has("text Lo " + number(t.x - 26) + "," + number(t.y + 3 - 5) + " 708090 0.70"));
    CHECK(r.has("text -- " + number(t.right() + 38 - 10) + "," + number(t.y + 3 - 5) + " 708090 0.70"));
    const double y = e.layout().track[2].y - 2.5 - 12 + 1;
    CHECK(r.has("text -1 " + number(t.x) + "," + number(y) + " 708090 0.70"));
    CHECK(r.has("text 0 117.5," + number(y) + " 708090 0.70"));
    CHECK(r.has("text +1 " + number(t.right() - 10) + "," + number(y) + " 708090 0.70"));
}

TEST(aBarAndItsRange) {
    ScopeSettings s = plain();
    s.showGrid = false;
    s.bandMeters = false;
    s.meterPosition = scope_layout::MeterRight;
    s.rangeHold = 5;
    s.barThickness = 6;
    ScopeEngine e = sized(s, 300, 260);
    play(e, 1, 100);
    const Rect t = e.layout().track[0];
    const double mid = t.y + t.h / 2;
    Recorder r = drawn(e);
    CHECK(r.has("fill " + described(Rect{t.x, mid, t.w, t.h / 2}) + " 102030 0.35"));
    CHECK(r.has("fill " + described(Rect{t.x, mid, t.w, t.h / 2}) + " 102030 0.50"));
    CHECK(r.has("fill " + described(Rect{t.x - 1, t.bottom() - 2, t.w + 2, 2}) + " 102030 0.50"));   // the cursor stays on the bar
    const Rect line = e.layout().legend[0];
    CHECK(r.has("text +1.00 " + number(line.x + line.w / 2 - 12.5) + "," + number(line.y + 1) + " 708090 0.70"));
    CHECK(r.has("text +1 " + number(e.layout().meter.right() - 6 - 10) + "," + number(t.bottom() - 10) + " 708090 0.70"));

    play(e, -1, 230);                                              // all the way over; the range still knows the other end
    r = drawn(e);
    CHECK(r.has("fill " + described(Rect{t.x, t.y, t.w, t.h / 2}) + " red 0.35"));
    CHECK(r.has("fill " + described(Rect{t.x, t.y, t.w, t.h / 2}) + " red"));
    CHECK(r.has("fill " + described(Rect{t.x, mid, t.w, t.h / 2}) + " 102030 0.35"));
    CHECK_EQ(r.count("text -1.00"), 1u);

    s.rangeHold = 0;
    e.applySettings(s);
    CHECK_EQ(drawn(e, e.layout().meter).count("fill"), 5u);        // background, track, bar, cursor, tick
}

TEST(bandBarsHaveTheBandsColours) {
    ScopeSettings s = plain();
    s.lowHz = 1000;
    s.rangeHold = 0;
    ScopeEngine e = sized(s, 300, 260);
    play(e, 1, 100);                                               // the highest note there is: only the last band sounds
    const auto of = [&](const Recorder& r, const char* colour) { return std::ranges::count_if(r.lines, [&](const std::string& l) { return l.ends_with(colour); }); };
    CHECK_EQ(of(drawn(e), "c0c0c0"), 2);
    CHECK_EQ(of(drawn(e), "102030 0.50"), 0);
    s.bandTrace = false;
    e.applySettings(s);
    play(e, 1, 100);
    CHECK_EQ(of(drawn(e), "c0c0c0"), 0);
    CHECK(of(drawn(e), "102030 0.50") >= 2);
}

TEST(scaleOnTheOuterEdge) {
    ScopeSettings s = plain();
    s.meterPosition = scope_layout::MeterLeft;
    const ScopeEngine e = sized(s, 300, 260);
    const Rect t = e.layout().track[2];
    CHECK(drawn(e).has("text -1 8," + number(t.y) + " 708090 0.70"));   // 6 + 16 - 4, less two characters
}

TEST(onlyTheDirtyPart) {
    const ScopeEngine e = sized(plain(), 300, 260);
    const Rect meter = e.layout().meter, plot = e.layout().plot;
    const Recorder scope = drawn(e, Rect{plot.x - 13, plot.y, 1, 1});   // the letters lie outside the plot
    CHECK_EQ(scope.count("stroke"), 1u);
    CHECK_EQ(scope.count("text --"), 0u);
    const Recorder bars = drawn(e, Rect{meter.right() - 1, meter.y, 1, 1});
    CHECK_EQ(bars.count("stroke"), 0u);
    CHECK_EQ(bars.count("text --"), 3u);
    CHECK(bars.has("fill 0,0 300x260 405060 0.75"));
    CHECK_EQ(drawn(e, Rect{plot.x - 15, plot.y, 1, 1}).lines.size(), 1u);
}

// A frame draws the second part alone: nothing in it may stand still for long, and nothing in the first may move.
TEST(theBarsAreDrawnApart) {
    for (const int position : {scope_layout::MeterBottom, scope_layout::MeterRight}) {
        ScopeSettings s = plain();
        s.meterPosition = position;
        ScopeEngine e = sized(s, 300, 260);
        const auto still = [&] { Recorder r; ScopePicture(std::make_shared<FixedTextMeasurer>(5, 10)).draw(r, e, false, {0, 0, 300, 260}); return r; };
        const auto bars = [&] { Recorder r; ScopePicture(std::make_shared<FixedTextMeasurer>(5, 10)).drawBars(r, e, false); return r; };
        const Recorder before = still(), silent = bars();
        CHECK_EQ(before.count("fill"), 1u + 3);                    // background, tracks
        CHECK_EQ(before.count("text"), 5u + 3 + 3);                // M S S L R, Lo Mid Hi, -1 0 +1
        CHECK_EQ(silent.count("fill"), 3u);                        // centre ticks
        CHECK_EQ(silent.count("text"), 3u);
        CHECK_EQ(silent.count("text --"), 3u);
        play(e, 1, 100);
        CHECK(still().lines == before.lines);
        CHECK(bars().lines != silent.lines);
        CHECK_EQ(bars().lines.size() + before.lines.size(), drawn(e).lines.size());
        s.showCorrelation = false;
        e.applySettings(s);
        CHECK(bars().lines.empty());
    }
}

TEST(theHostsAppearanceCountsUnderSystemOnly) {
    ScopeSettings s = plain();
    s.showCorrelation = s.showGrid = s.showLabels = false;
    s.light.background = 0xFF111111;
    const auto background = [&](ColorMode mode, bool hostDark) {
        s.colours = mode;
        Recorder r;
        ScopePicture(std::make_shared<FixedTextMeasurer>(5, 10)).draw(r, sized(s, 50, 50), hostDark, {0, 0, 50, 50});
        return r.lines.at(0) == "fill 0,0 50x50 111111" ? 'l' : 'd';
    };
    CHECK_EQ(background(ColorModeSystem, false), 'l');
    CHECK_EQ(background(ColorModeSystem, true), 'd');
    CHECK_EQ(background(ColorModeLight, true), 'l');
    CHECK_EQ(background(ColorModeDark, false), 'd');
}

TEST(measuresEachTextOnce) {
    struct Counting final : TextMeasurer {
        FixedTextMeasurer fixed{5, 10};
        std::vector<std::string> asked;
        TextMetrics measure(std::string_view s, const Font& f) override { asked.emplace_back(s); return fixed.measure(s, f); }
        TextSpan span(std::string_view s, const Font& f, std::size_t from, std::size_t to) override { return fixed.span(s, f, from, to); }
        std::string truncated(std::string_view s, const Font& f, double w) override { return fixed.truncated(s, f, w); }
        double wrappedHeight(std::string_view s, const Font& f, double w, int n) override { return fixed.wrappedHeight(s, f, w, n); }
    };
    const auto text = std::make_shared<Counting>();
    ScopePicture picture(text);
    const ScopeEngine e = sized(plain(), 300, 260);
    Recorder first, second;
    picture.draw(first, e, false, {0, 0, 300, 260});
    picture.drawBars(first, e, false);
    CHECK_EQ(text->asked.size(), 11u);                             // M S L R, Lo Mid Hi, -1 0 +1, --
    picture.draw(second, e, false, {0, 0, 300, 260});
    picture.drawBars(second, e, false);
    CHECK_EQ(text->asked.size(), 11u);
    CHECK(first.lines == second.lines);
}

TEST(readouts) {
    CHECK_EQ(readout({.value = 1, .silent = true}), "--");
    CHECK_EQ(readout({.value = 0, .silent = false}), "+0.00");
    CHECK_EQ(readout({.value = -0.0f, .silent = false}), "-0.00");
    CHECK_EQ(readout({.value = -0.001f, .silent = false}), "-0.00");
    CHECK_EQ(readout({.value = 0.125f, .silent = false}), "+0.12");   // a tie goes to the even digit
    CHECK_EQ(readout({.value = 0.375f, .silent = false}), "+0.38");
    CHECK_EQ(readout({.value = -1, .silent = false}), "-1.00");
}
