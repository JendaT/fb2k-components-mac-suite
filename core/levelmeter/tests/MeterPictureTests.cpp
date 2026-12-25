//
//  MeterPictureTests.cpp
//  core/levelmeter
//
//  What is drawn, as calls to the canvas, and what a click resets. The
//  pixels are compared by Scripts/preview.sh of the Mac component.
//

#include "levelmeter/MeterPicture.h"
#include "common/tests/Fakes.h"
#include "levelmeter/tests/Fixture.h"
#include "levelmeter/tests/HitTable.h"
#include <algorithm>
#include <limits>
#include <memory>

using namespace jl;
using namespace jl::levelmeter;

namespace {

struct Call {
    enum class Kind { Fill, Stroke, Gradient, Text, Clip, Offset, Pop } kind;
    Shape shape;
    Paint paint;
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
    void stroke(const Shape &s, const Paint &p, const Stroke &, const Shadow *shadow) override {
        add({ .kind = Call::Kind::Stroke, .shape = s, .paint = p }, shadow);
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
    std::vector<Call> needles;
    for (const Call &call : c.calls) if (call.kind == Call::Kind::Stroke) needles.push_back(call);
    CHECK_EQ(needles.size(), 2u);
    CHECK(drawn(needles[0].paint) == Drawn(0xFFB3241A, 1));        // the left channel lies on top
    CHECK(drawn(needles[1].paint) == Drawn(0xFF161412, 1));
    CHECK(needles[0].shadow && needles[1].shadow);
}
