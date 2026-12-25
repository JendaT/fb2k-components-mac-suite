//
//  MeterPictureTests.cpp
//  core/levelmeter
//
//  What is drawn, as calls to the canvas, and what a click resets. The
//  pixels are compared by Scripts/preview.sh of the Mac component.
//

#include "levelmeter/MeterPicture.h"
#include "common/tests/Fakes.h"
#include "levelmeter/BarPicture.h"
#include "levelmeter/MeterScale.h"
#include "levelmeter/tests/Fixture.h"
#include "levelmeter/tests/HitTable.h"
#include <algorithm>
#include <cmath>
#include <iterator>
#include <limits>
#include <memory>
#include <numbers>

using namespace jl;
using namespace jl::levelmeter;

namespace {

struct Call {
    enum class Kind { Fill, Stroke, Gradient, Text, Clip, Offset, Pop } kind;
    Shape shape;
    Paint paint;
    Stroke how;
    std::string text;
    Point at;
    Font font;
    Gradient gradient;
    std::optional<Shadow> shadow;
};

class Recorder final : public Canvas {
public:
    std::vector<Call> calls;
    int depth = 0;

    void fill(const Shape &s, const Paint &p, const Shadow *shadow) override { add({ .kind = Call::Kind::Fill, .shape = s, .paint = p }, shadow); }
    void stroke(const Shape &s, const Paint &p, const Stroke &how, const Shadow *shadow) override {
        add({ .kind = Call::Kind::Stroke, .shape = s, .paint = p, .how = how }, shadow);
    }
    void gradient(const Gradient &g) override { add({ .kind = Call::Kind::Gradient, .gradient = g }); }
    void text(std::string_view s, Point corner, const Font &font, const Paint &p) override {
        add({ .kind = Call::Kind::Text, .paint = p, .text = std::string(s), .at = corner, .font = font });
    }
    void pushClip(const Shape &s) override { ++depth; add({ .kind = Call::Kind::Clip, .shape = s }); }
    void pushOffset(Point by) override { ++depth; add({ .kind = Call::Kind::Offset, .at = by }); }
    void pop() override { --depth; CHECK(depth >= 0); add({ .kind = Call::Kind::Pop }); }

    std::vector<std::string> texts() const {
        std::vector<std::string> out;
        for (const Call &c : calls) if (c.kind == Call::Kind::Text) out.push_back(c.text);
        return out;
    }
    const Call *find(std::string_view text) const {
        const auto it = std::ranges::find(calls, text, &Call::text);
        return it == calls.end() || text.empty() ? nullptr : &*it;
    }

private:
    void add(Call c, const Shadow *shadow = nullptr) {
        if (shadow) c.shadow = *shadow;
        calls.push_back(std::move(c));
    }
};

std::string all(const std::vector<std::string> &texts) {
    std::string out;
    for (const std::string &t : texts) out += (out.empty() ? "" : " ") + t;
    return out;
}

// The stored colour and what the paint adds to its alpha.
struct Drawn { std::uint32_t argb; double alpha; bool operator==(const Drawn &) const = default; };
Drawn drawn(const Paint &p) {
    const Colour c = std::get<Colour>(p.source);
    CHECK(c.space == ColourSpace::DisplayP3);
    return { Argb::from(c.value).value, p.alpha };
}

constexpr Size kTall{ 260, 420 };

Recorder draw(const DisplaySettings &s, const Snapshot &snap = {}, Pass pass = Pass::All, Rect bounds = { 0, 0, kTall.w, kTall.h },
              double characterWidth = 4) {
    Recorder canvas;
    FixedTextMeasurer measurer(characterWidth, 10);
    MeterPicture().draw(canvas, measurer, bounds, s, snap, pass);
    CHECK_EQ(canvas.depth, 0);
    return canvas;
}

DisplaySettings analog(FaceStyle face = FaceStyle::Vintage) {
    DisplaySettings s;
    s.style = MeterStyle::Analog;
    s.face = face;
    return s;
}

Snapshot playing() {
    Snapshot n;
    n.ch[0] = { .peakDb = -4, .holdDb = -2, .rmsDb = -10, .maxDb = -0.04f, .clip = false, .needleDb = 0 };
    n.ch[1] = { .peakDb = -5, .holdDb = -3, .rmsDb = -11, .maxDb = 0.4f, .clip = true, .needleDb = 1 };
    n.momentary = -13;
    n.shortTerm = -15.5;
    n.integrated = -14.25;
    n.range = 6.125;
    n.truePeakMaxDb = -0.5;
    n.stereoSilent = false;
    return n;
}

BarScale scaleOf(const DisplaySettings &s, double kReference) { return BarScale(s.floorDb, s.spacing, kReference); }

// What is filled inside each bar's clip (L, R, M, S), and after it up to the next one.
struct BarCalls { std::vector<Call> inside, after; };
std::vector<BarCalls> barCalls(const Recorder &c) {
    std::vector<BarCalls> out;
    bool inside = false;
    for (const Call &call : c.calls) {
        if (call.kind == Call::Kind::Clip) { out.emplace_back(); inside = true; }
        else if (call.kind == Call::Kind::Pop) inside = false;
        else if (!out.empty()) (inside ? out.back().inside : out.back().after).push_back(call);
    }
    return out;
}

// A rectangle's two ends along a bar: 0 at the floor, 1 at the top.
struct Ends { double from, to; };
Ends along(const Rect &bar, bool vertical, const Rect &r) {
    if (vertical) return { (bar.bottom() - r.bottom()) / bar.h, (bar.bottom() - r.y) / bar.h };
    return { (r.x - bar.x) / bar.w, (r.right() - bar.x) / bar.w };
}

// The two ends of a straight line, and its angle from the vertical.
struct Ray {
    Point from, to;
    explicit Ray(const Call &c) : from(c.shape.path.front().a), to(c.shape.path.back().a) { CHECK_EQ(c.shape.path.size(), 2u); }
    double degrees() const { return std::atan2(to.x - from.x, from.y - to.y) * 180 / std::numbers::pi; }
    double distance(Point p) const {
        return std::fabs((to.x - from.x) * (p.y - from.y) - (to.y - from.y) * (p.x - from.x)) / std::hypot(to.x - from.x, to.y - from.y);
    }
};
std::vector<Call> strokes(const Recorder &c) {
    std::vector<Call> out;
    std::ranges::copy_if(c.calls, std::back_inserter(out), [](const Call &call) { return call.kind == Call::Kind::Stroke; });
    return out;
}

} // namespace

TEST(before_the_first_drawing_nothing_is_hit) {
    MeterPicture p;
    CHECK(p.hitTest({ 0, 0 }) == HitArea::None);
    CHECK(p.hitTest({ 2, 2 }) == HitArea::None);
}

TEST(what_a_click_resets) {
    checkFixture(hit_table::table([](double w, double h, const DisplaySettings &s, const Snapshot &snap) {
        const auto p = std::make_shared<MeterPicture>();
        Recorder canvas;
        FixedTextMeasurer measurer(5);
        p->draw(canvas, measurer, { 0, 0, w, h }, s, snap);
        return [p](double x, double y) { return p->hitTest({ x, y }); };
    }), JL_FIXTURES "/hits.txt");
}

TEST(the_texts_of_the_digital_meter) {
    DisplaySettings s;
    CHECK_EQ(all(draw(s, playing(), Pass::Live).texts()),
             "0.0 0.4 -13.0 -15.5 I -14.2 LUFS LRA 6.1 LU TP -0.5 dBTP PLR 13.8 LU -1 +1 L R");
    s.truePeak = false;
    CHECK_EQ(all(draw(s, Snapshot(), Pass::Live).texts()),
             "\u2013 \u2013 \u2013 \u2013 I \u2013 LUFS LRA \u2013 LU PK \u2013 dBFS PLR \u2013 LU -1 +1 L R");
    const auto unit = [&](ScaleType scale) {
        s.scale = scale;
        const auto t = draw(s, {}, Pass::Static).texts();
        CHECK_EQ(t.back(), "LUFS");
        return t[t.size() - 2];
    };
    CHECK_EQ(unit(ScaleType::Dbfs), "dB");
    CHECK_EQ(unit(ScaleType::K20), "K-20");
    CHECK_EQ(unit(ScaleType::K14), "K-14");
    CHECK_EQ(unit(ScaleType::K12), "K-12");
    CHECK(draw(s, {}, Pass::Static).find("+4"));
}

TEST(the_layers_together_are_the_whole_picture) {
    for (const DisplaySettings &s : { DisplaySettings(), analog() }) {
        const auto count = [&](Pass pass) { return draw(s, playing(), pass).calls.size(); };
        const std::size_t still = count(Pass::Static), live = count(Pass::Live), over = count(Pass::Overlay);
        // The digital layers share one offset, which each sets and takes back.
        CHECK_EQ(count(Pass::All), still + live + over - (s.style == MeterStyle::Digital ? 2 : 0));
        CHECK_EQ(over == 0, s.style == MeterStyle::Digital);
    }
}

TEST(the_background) {
    DisplaySettings s;
    CHECK(draw(s).calls[0].shape.rect == Rect(0, 0, kTall.w, kTall.h));
    CHECK(drawn(draw(s).calls[0].paint) == Drawn(s.palette.background, 1));
    CHECK(draw(s, {}, Pass::Live).calls[0].kind == Call::Kind::Offset);
    s.palette.background = 0;                        // glass
    CHECK(draw(s).calls[0].kind == Call::Kind::Offset);
}

TEST(a_panel_that_does_not_begin_at_0) {
    const Recorder c = draw({}, {}, Pass::All, { 7, 9, kTall.w, kTall.h });
    CHECK(c.calls[0].shape.rect == Rect(7, 9, kTall.w, kTall.h));
    CHECK(c.calls[1].kind == Call::Kind::Offset && c.calls[1].at == Point(7, 9));
}

TEST(wide_text_is_shrunk_to_its_box_but_not_below_6_points) {
    // At 10 points a character "LUFS" takes 40 of the scale's 26 points.
    const Call *unit = nullptr;
    Recorder c = draw({}, {}, Pass::Static, { 0, 0, kTall.w, kTall.h }, 10);
    CHECK((unit = c.find("LUFS")));
    CHECK_EQ(unit->font.size, 6.0);                  // 8 * 26 / 40 would be 5.2
    CHECK_EQ(unit->font.shrunkFrom, 8.0);
    c = draw({}, {}, Pass::Static, { 0, 0, kTall.w, kTall.h }, 7);
    CHECK((unit = c.find("LUFS")));
    CHECK_NEAR(unit->font.size, 8.0 * 26 / 28, 1e-9);
    c = draw({}, {}, Pass::Static);
    CHECK((unit = c.find("LUFS")));
    CHECK_EQ(unit->font.size, 8.0);
    CHECK_EQ(unit->font.shrunkFrom, 0.0);
}

TEST(scale_ticks_after_the_first_number_have_its_colour) {
    const DisplaySettings s;
    const Recorder c = draw(s, {}, Pass::Static);
    int before = 0, after = 0;
    bool numbered = false;
    for (std::size_t i = 2; i < c.calls.size(); ++i) {   // after the background and the offset
        const Call &call = c.calls[i];
        if (call.kind == Call::Kind::Text) { numbered = true; continue; }
        if (call.kind != Call::Kind::Fill) break;
        if (call.shape.rect.x > 130) break;              // the loudness scale begins anew
        CHECK(drawn(call.paint) == Drawn(s.palette.text, numbered ? 0.62 : 0.35));
        ++(numbered ? after : before);
    }
    CHECK_EQ(before, 2);
    CHECK(after > 10);
}

TEST(readouts_and_clip_lights) {
    const DisplaySettings s;
    const Palette &p = s.palette;
    const Recorder c = draw(s, playing(), Pass::Live);
    CHECK(drawn(c.find("0.0")->paint) == Drawn(p.text, 0.92));
    CHECK(drawn(c.find("0.4")->paint) == Drawn(0xFFFFFFFF, 1));    // clipped: white on the over colour
    CHECK(drawn((c.find("0.4") - 1)->paint) == Drawn(p.over, 1));
    CHECK(drawn(c.find("-13.0")->paint) == Drawn(p.warn, 1));      // above the target
    CHECK(drawn(c.find("-15.5")->paint) == Drawn(p.text, 0.92));
    CHECK(drawn(c.find("-0.5")->paint) == Drawn(p.over, 1));       // a true peak above -1
}

TEST(gaps_between_segments_are_opaque_on_glass_too) {
    DisplaySettings s;
    s.segments = true;
    s.palette.background = 0;
    const Recorder c = draw(s, playing(), Pass::Live);
    CHECK(std::ranges::any_of(c.calls, [](const Call &call) {
        return call.kind == Call::Kind::Fill && call.shape.rect.h == 1 && drawn(call.paint) == Drawn(0xFF000000, 1);
    }));
}

TEST(the_theme_face_is_opaque_on_glass_too) {
    DisplaySettings s = analog(FaceStyle::Theme);
    s.palette.background = 0;
    s.palette.text = 0xFF000000;
    const Recorder c = draw(s, {}, Pass::Static);
    const auto g = std::ranges::find(c.calls, Call::Kind::Gradient, &Call::kind);
    CHECK(g != c.calls.end());
    CHECK_EQ(Argb::from(g->gradient.stops[1].second.value).value, 0xFF000000u);
}

TEST(the_faces) {
    DisplaySettings s = analog();
    const Rect wide{ 0, 0, 560, 200 };
    const auto lastTexts = [&](const Snapshot &snap, Rect bounds) {
        const auto t = draw(s, snap, Pass::Static, bounds).texts();
        return all({ t.end() - 4, t.end() });
    };
    CHECK_EQ(lastTexts({}, wide), "100 VU R 0 = -18 dBFS");
    s.referenceDbfs = -12.5;                         // a tie goes to the even number
    s.needle = NeedleBallistics::PpmDin;
    CHECK_EQ(lastTexts({}, wide), "100 PPM R 0 = -12 dBFS");
    Snapshot mono;
    mono.channels = 1;
    CHECK_EQ(lastTexts(mono, wide), "100 PPM MONO 0 = -12 dBFS");
    s.needleLayout = NeedleLayout::Single;
    const Recorder c = draw(s, {}, Pass::Static, wide);
    const Call *left = c.find("L"), *right = c.find("R");
    CHECK(left && right);
    CHECK_EQ(right->at.x - left->at.x, 12.0);        // three characters on
    CHECK(drawn(left->paint) == Drawn(0xFF161412, 1));
    CHECK(drawn(right->paint) == Drawn(0xFFB3241A, 1));
    CHECK(draw(s, {}, Pass::All, { 0, 0, 60, 30 }).texts().empty());   // too small: the background alone
}

TEST(two_faces_lie_beside_or_above_each_other) {
    const auto faces = [](Rect bounds) {
        std::vector<Rect> out;
        for (const Call &c : draw(analog(), {}, Pass::Static, bounds).calls) {
            if (c.kind == Call::Kind::Fill && c.shape.kind == Shape::Kind::Rounded) out.push_back(c.shape.rect);
        }
        CHECK_EQ(out.size(), 2u);
        out.resize(2);
        return out;
    };
    const auto wide = faces({ 0, 0, 560, 200 }), tall = faces({ 0, 0, 260, 380 });
    CHECK(wide[0].y == wide[1].y && wide[0].right() < wide[1].x);
    CHECK(tall[0].x == tall[1].x && tall[0].bottom() < tall[1].y);
}

TEST(the_needles_and_the_peak_light) {
    DisplaySettings s = analog();
    s.needleLayout = NeedleLayout::Single;
    const Rect bounds{ 0, 0, 320, 210 };
    Snapshot snap = playing();
    const auto light = [&] {
        const Recorder c = draw(s, snap, Pass::Live, bounds);
        const auto it = std::ranges::find(c.calls, Call::Kind::Fill, &Call::kind);
        CHECK(it != c.calls.end());
        CHECK_EQ(it->shadow.has_value(), drawn(it->paint) == Drawn(0xFFFF4A2E, 1));
        return it->shadow.has_value();
    };
    CHECK(!light());
    snap.ch[1].peakDb = -0.5;                        // one of the two is enough
    CHECK(light());
    s.peakLedDbfs = 0;
    CHECK(!light());
    s.peakLed = false;
    const Recorder c = draw(s, snap, Pass::Live, bounds);
    const std::vector<Call> needles = strokes(c);
    CHECK_EQ(needles.size(), 2u);
    CHECK(drawn(needles[0].paint) == Drawn(0xFFB3241A, 1));        // the left channel lies on top
    CHECK(drawn(needles[1].paint) == Drawn(0xFF161412, 1));
    CHECK(needles[0].shadow && needles[1].shadow);
}

TEST(the_level_bars_show_their_readings) {
    for (const Size panel : { kTall, Size{ 560, 120 } }) {
        DisplaySettings s;
        const Snapshot n = playing();
        const auto layout = barLayout(panel, s);
        const bool vertical = layout.vertical;
        CHECK_EQ(vertical, panel == kTall);
        const BarScale scale = scaleOf(s, 0);
        const double warn = scale.position(s.warnDb), over = scale.position(s.overDb);
        const auto check = [&](int channel, double solid, double light, double hold) {
            const Rect &bar = layout.bar[channel];
            const auto bars = barCalls(draw(s, n, Pass::Live, { 0, 0, panel.w, panel.h }));
            CHECK_EQ(bars.size(), 4u);
            double full = 0, column = 0, tint = 0, marker = 0;
            const auto &fills = bars[channel].inside;
            for (std::size_t i = 1; i < fills.size(); ++i) {   // after the empty track
                const Rect &r = fills[i].shape.rect;
                const Ends e = along(bar, vertical, r);
                const double middle = (e.from + e.to) / 2, length = vertical ? r.h : r.w;
                const auto colour = middle >= over ? s.palette.over : middle >= warn ? s.palette.warn : s.palette.safe;
                CHECK_EQ(drawn(fills[i].paint).argb, colour);
                if (std::fabs(length - 1) < 1e-9) { CHECK_NEAR(middle, scale.position(solid), 1e-9); continue; }
                if (std::fabs(length - 2) < 1e-9) { marker = middle; continue; }
                const bool wide = vertical ? r.w == bar.w : r.h == bar.h;
                double &end = !wide ? column : fills[i].paint.alpha == 1 ? full : tint;
                // Each part begins where the one before it ends.
                CHECK_NEAR(e.from, end > 0 ? end : wide && fills[i].paint.alpha == 1 ? 0 : scale.position(solid), 1e-9);
                end = e.to;
            }
            const auto at = [&](double db) { return std::isfinite(db) ? scale.position(db) : 0; };
            CHECK_NEAR(full, at(solid), 1e-9);
            CHECK_NEAR(column, at(light), 1e-9);
            CHECK_NEAR(tint, at(light), 1e-9);
            CHECK_NEAR(marker, at(hold), 1e-9);
        };
        const double none = -std::numeric_limits<double>::infinity();
        for (int c = 0; c < 2; ++c) {
            s.barMode = BarMode::PeakAndRms;
            check(c, n.ch[c].rmsDb, n.ch[c].peakDb, n.ch[c].holdDb);
            s.barMode = BarMode::Peak;
            check(c, n.ch[c].peakDb, none, n.ch[c].holdDb);
            s.barMode = BarMode::Rms;
            check(c, n.ch[c].rmsDb, none, none);
        }
    }
}

TEST(the_loudness_bars_and_their_target) {
    for (const Size panel : { kTall, Size{ 560, 120 } }) {
        DisplaySettings s;
        s.loudnessTarget = -15;                          // between the two readings
        const Snapshot n = playing();
        const auto layout = barLayout(panel, s);
        const BarScale scale = scaleOf(s, 0);
        const double target = scale.position(s.loudnessTarget);
        const auto bars = barCalls(draw(s, n, Pass::Live, { 0, 0, panel.w, panel.h }));
        CHECK_EQ(bars.size(), 4u);
        const auto ends = [&](int bar, std::size_t fill) { return along(layout.bar[bar], layout.vertical, bars[bar].inside.at(fill).shape.rect); };
        using meter_layout::BarM, meter_layout::BarS;
        CHECK_NEAR(ends(BarM, 1).to, target, 1e-9);      // its own colour up to the target, then the warning
        CHECK_NEAR(ends(BarM, 2).to, scale.position(n.momentary), 1e-9);
        CHECK(drawn(bars[BarM].inside[1].paint) == Drawn(s.palette.loudness, 1));
        CHECK(drawn(bars[BarM].inside[2].paint) == Drawn(s.palette.warn, 1));
        CHECK_NEAR(ends(BarS, 1).to, scale.position(n.shortTerm), 1e-9);
        CHECK(drawn(bars[BarS].inside[1].paint) == Drawn(s.palette.loudness, 1));
        for (const int bar : { int(BarM), int(BarS) }) {
            const Call &line = bars[bar].after.at(0);
            const Ends e = along(layout.bar[bar], layout.vertical, line.shape.rect);
            CHECK_NEAR((e.from + e.to) / 2, target, 1e-9);
            CHECK(drawn(line.paint) == Drawn(s.palette.text, 0.8));
        }
    }
}

TEST(text_is_centred_or_ends_at_the_right) {
    const DisplaySettings s;
    const Recorder c = draw(s, playing(), Pass::Live);   // a character is 4 by 10
    const auto layout = barLayout(kTall, s);
    const Rect &box = layout.readout[1];
    CHECK_NEAR(c.find("0.4")->at.x + 6, box.centre().x, 1e-9);
    CHECK_NEAR(c.find("0.4")->at.y + 5, box.centre().y, 1e-9);
    // The figures end 3 points before their units.
    CHECK_NEAR(c.find("-14.2")->at.x + 20, c.find("LUFS")->at.x - 3, 1e-9);
    CHECK_NEAR(c.find("-0.5")->at.x + 16, c.find("dBTP")->at.x - 3, 1e-9);
    CHECK_EQ(c.find("LUFS")->at.x, c.find("dBTP")->at.x);
    CHECK_EQ(c.find("I")->at.x, layout.stats.x);         // names begin at the left

    DisplaySettings faces = analog();
    faces.needleLayout = NeedleLayout::Single;
    const Recorder f = draw(faces, {}, Pass::Static, { 0, 0, 320, 210 });
    const auto clip = std::ranges::find(f.calls, Call::Kind::Clip, &Call::kind);
    CHECK(clip != f.calls.end());
    CHECK_NEAR(f.find("VU")->at.x + 4, clip->shape.rect.centre().x, 1e-9);
}

TEST(the_stereo_strips) {
    const DisplaySettings s;
    const Palette &p = s.palette;
    const auto layout = barLayout(kTall, s);
    // After the names at both ends: the track, then the value from the middle on, its marker and the middle line.
    const auto check = [&](bool balance, double value, double deflection, std::uint32_t colour) {
        Snapshot n = playing();
        (balance ? n.balanceDb : n.correlation) = static_cast<float>(value);
        const Recorder c = draw(s, n, Pass::Live);
        const Rect &row = balance ? layout.balance : layout.correlation;
        const Call *name = c.find(balance ? "R" : "+1");
        CHECK(name && name + 4 < c.calls.data() + c.calls.size());
        const Rect track = name[1].shape.rect, bar = name[2].shape.rect, marker = name[3].shape.rect, middle = name[4].shape.rect;
        CHECK_NEAR(track.centre().x, row.centre().x, 1e-9);
        CHECK_NEAR(track.centre().y, row.centre().y, 0.5);
        const double mid = middle.centre().x, end = mid + deflection * track.w / 2;
        CHECK_NEAR(mid, track.centre().x, 0.5);
        CHECK_NEAR(bar.x, std::min(mid, end), 1e-4);
        CHECK_NEAR(bar.right(), std::max(mid, end), 1e-4);
        CHECK_NEAR(marker.centre().x, std::clamp(end, track.x + 1, track.right() - 1), 1e-4);
        CHECK(drawn(name[2].paint) == Drawn(colour, 0.9));
        CHECK(drawn(name[3].paint) == Drawn(colour, 1));
    };
    check(false, -0.5, -0.5, p.over);
    check(false, 0.25, 0.25, p.warn);
    check(false, 0.5, 0.5, p.safe);
    check(false, 1, 1, p.safe);
    check(true, 3, 0.25, p.safe);
    check(true, -6, -0.5, p.warn);
    check(true, 6, 0.5, p.warn);
    check(true, 40, 1, p.warn);                          // full from 12 dB on
}

TEST(a_mono_track_still_shows_its_correlation) {
    DisplaySettings s;
    Snapshot n;
    n.stereoSilent = true;                               // as the engine reports every mono source
    const auto count = [&] { return draw(s, n, Pass::Live).calls.size(); };
    const std::size_t silent = count();
    n.channels = 1;
    CHECK_EQ(count(), silent + 2);                       // the value and its marker, in the upper strip alone
    s.showCorrelation = false;
    const std::size_t balance = count();
    n.channels = 2;
    CHECK_EQ(count(), balance);
}

TEST(scale_numbers_do_not_overlap) {
    // End numbers are pulled inside the scale and can meet the one before them.
    for (const double textScale : { 1.0, 1.4 }) {
        DisplaySettings s;
        s.textScale = textScale;
        for (double width = 300; width <= 800; width += 2) {
            const auto layout = barLayout({ width, 50 }, s);
            CHECK(!layout.vertical);
            const Recorder c = draw(s, {}, Pass::Static, { 0, 0, width, 50 });
            double last = -1000;
            int numbers = 0;
            for (const Call &call : c.calls) {
                if (call.kind != Call::Kind::Text) continue;
                if (call.text == "L") break;             // the bars' names follow the scale
                const double centre = call.at.x + 2.0 * static_cast<double>(call.text.size());
                CHECK(std::fabs(centre - last) >= 28 * textScale - 6 - 1e-9);
                last = centre;
                ++numbers;
            }
            CHECK(numbers >= 2);
        }
    }
}

TEST(the_needles_point_to_their_readings) {
    DisplaySettings s = analog();
    s.needleLayout = NeedleLayout::Single;
    s.peakLed = false;
    const Rect bounds{ 0, 0, 320, 210 };
    Snapshot n;
    n.ch[0].needleDb = 0;
    n.ch[1].needleDb = -20;
    const auto needles = strokes(draw(s, n, Pass::Live, bounds));
    CHECK_EQ(needles.size(), 2u);
    const Ray right(needles.at(0)), left(needles.at(1));
    CHECK_NEAR(left.degrees(), vu_face::angle(n.ch[0].needleDb), 1e-9);
    CHECK_NEAR(right.degrees(), vu_face::angle(n.ch[1].needleDb), 1e-9);
    for (const Call &needle : needles) {
        CHECK(needle.how.cap == Stroke::Cap::Round);
        CHECK(needle.shadow->dx > 0 && needle.shadow->dy > 0);     // to the right and down
    }

    // The scale: its arc up to 0, the red band, the red arc, then a mark for each number.
    const auto scale = strokes(draw(s, n, Pass::Static, bounds));
    const std::vector<double> &marks = vu_face::majorMarks();
    CHECK(scale.size() > 3 + marks.size());
    const Path &black = scale[0].shape.path, &red = scale[2].shape.path;
    CHECK(drawn(scale[0].paint) == Drawn(0xFF231F1A, 1));
    CHECK(drawn(scale[2].paint) == Drawn(0xFFC4291C, 1));
    CHECK_NEAR(black.back().a.x, red.front().a.x, 1e-9);
    CHECK_NEAR(black.back().a.y, red.front().a.y, 1e-9);
    for (std::size_t i = 0; i < marks.size(); ++i) {
        const Ray mark(scale[3 + i]);
        CHECK_NEAR(mark.degrees(), vu_face::angle(marks[i]), 1e-9);
        CHECK_NEAR(scale[3 + i].how.width, 1.4 * scale[0].how.width, 1e-9);
        if (marks[i] != 0) continue;
        CHECK_NEAR(mark.from.x, red.front().a.x, 1e-9);            // on the arc
        CHECK_NEAR(mark.from.y, red.front().a.y, 1e-9);
        CHECK(left.distance(mark.from) < 1e-9 && left.distance(mark.to) < 1e-9);   // under the needle at 0
    }
}

TEST(the_light_and_the_glare_of_a_face) {
    DisplaySettings s = analog(FaceStyle::Theme);
    s.needleLayout = NeedleLayout::Single;
    const auto parts = [&](Pass pass) {
        const Recorder c = draw(s, {}, pass, { 0, 0, 320, 210 });
        const auto clip = std::ranges::find(c.calls, Call::Kind::Clip, &Call::kind);
        const auto light = std::ranges::find(c.calls, Call::Kind::Gradient, &Call::kind);
        CHECK(clip != c.calls.end() && light != c.calls.end());
        return std::pair(clip->shape.rect, light->gradient);
    };
    const auto [window, light] = parts(Pass::Static);
    CHECK(light.radial && light.extendEnd);
    CHECK_NEAR(light.from.x, window.centre().x, 1e-9);
    CHECK_NEAR(light.radius, window.w * 0.72, 1e-9);
    for (const bool dark : { true, false }) {
        s.palette.dark = dark;
        const auto [same, glare] = parts(Pass::Overlay);
        CHECK(!glare.radial && glare.from.y == window.y && glare.to.y < window.centre().y + 1e-9);
        CHECK_NEAR(glare.stops[0].second.value.a, dark ? 0.05 : 0.10, 1e-9);
        CHECK_EQ(glare.stops[1].second.value.a, 0.0);
    }
}
