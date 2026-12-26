//
//  CursorEffectModelTests.cpp
//  foo_wave_seekbar_mac
//
//  What each cursor effect asks the painter to draw. How it looks is in the
//  Mac's ViewReferenceTests.
//

#include "PictureFakes.h"
#include "wave_seekbar/CursorEffectModel.h"
#include "wave_seekbar/SeekbarSettings.h"

using namespace jl;
using namespace jl::wave_seekbar;
using namespace jl::wave_seekbar::settings;
using namespace picturefakes;

namespace {

struct Stage {
    WaveformData data = track();
    FakePainter painter;
    WaveformPicture picture{ painter };
    CursorEffectModel effects{ painter };
    CursorEffectModel::Frame f;
    WaveformLook look;

    explicit Stage(int effect) {
        // A pattern of loud and quiet, so sparks have something to burst on
        for (std::size_t i = 0; i < data.blockRms[0].size(); ++i) data.blockRms[0][i] = data.blockRms[1][i] = i % 50 < 10 ? 0.5f : 0.05f;
        look.style = StyleTwoTone;
        look.tokens = theme::deriveTokens({ 0.9f, 0.6f, 0.2f }, { 0, 0, 0 });
        show(400, false);

        f.effect = effect;
        f.dimming = 0.5;
        f.width = 400;
        f.height = 100;
        f.across = f.position = 0.5;
        f.duration = 40;
        f.scale = 2;
        f.tokens = look.tokens;
        f.time = f.now = 100.0;
        f.data = &data;
        f.picture = &picture;
        f.style = StyleTwoTone;
        f.lanes = 2;
        f.waveY = 8;
        f.waveHeight = 84;
    }
    // The waveform, `width` points wide
    void show(double width, bool resizing) {
        FakeCanvas canvas;
        WaveformPicture::Frame drawn;
        drawn.data = &data;
        drawn.rect = { 0, 8, width, 84 };
        drawn.pixelWidth = static_cast<std::size_t>(width * 2);
        drawn.pixelHeight = 168;
        drawn.scale = 2;
        drawn.resizing = resizing;
        picture.draw(canvas, drawn, look);
    }
    const std::vector<DimStep> &draw() {
        effects.draw(f);
        return painter.steps;
    }
};

std::size_t dotsIn(const std::vector<DotBatch> &batches) {
    std::size_t n = 0;
    for (const DotBatch &b : batches) n += b.dots.size();
    return n;
}

void testDimming() {
    TEST_CASE("dimming");
    Stage s(CursorEffectNone);
    CHECK(s.draw().size() == 1 && s.painter.steps[0].rect == (Rect{ 0, 0, 200, 100 }) && s.painter.steps[0].alpha == 0.5, "up to the cursor");
    s.f.across = 1.2;
    CHECK(s.draw()[0].rect.w == 450, "all of the view, the effects out of sight");
    s.painter.steps.clear();
    s.f.across = 0.0;
    CHECK(s.draw().empty(), "nothing played in view");

    Stage fade(CursorEffectGradient);
    CHECK(fade.draw().size() == 2 && fade.painter.steps[0].rect.w == 192, "a fiftieth of the width fades");
    CHECK(fade.painter.steps[1].kind == DimStep::Kind::Fade && fade.painter.steps[1].rect == (Rect{ 192, 0, 8, 100 }), "the fade");
    fade.f.across = 0.01;
    CHECK(fade.draw().size() == 1 && fade.painter.steps[0].rect.x == -4, "the fade alone at the start");
}

void testMoving() {
    TEST_CASE("moving");
    Stage pulse(CursorEffectPulse);
    pulse.f.time = 0.0;
    CHECK_NEAR(pulse.draw()[0].alpha, 0.5 * 0.65, 1e-9, "half way");
    pulse.f.time = 0.25 / 1.5;
    CHECK_NEAR(pulse.draw()[0].alpha, 0.5, 1e-9, "one and a half a second");
    pulse.f.sync = true;
    pulse.f.tagBpm = 120;
    pulse.f.time = 0.125;
    CHECK_NEAR(pulse.draw()[0].alpha, 0.5, 1e-9, "by the tag's tempo");
    pulse.f.beatsPerMinute = 60;
    pulse.f.time = 0.25;
    CHECK_NEAR(pulse.draw()[0].alpha, 0.5, 1e-9, "the grid's goes before it");
    pulse.f.sync = false;
    CHECK(pulse.draw()[0].alpha != 0.5, "only with sync on");

    Stage lines(CursorEffectScanline);
    CHECK(lines.draw().size() == 5, "four lines over the dimming");
    for (std::size_t i = 1; i < 5; ++i) {
        const DimStep &l = lines.painter.steps[i];
        CHECK(l.kind == DimStep::Kind::Line && l.wave && std::fabs(l.rect.x - 200) <= 30 && l.rect.w == 1.5, "near the cursor");
    }
    lines.f.across = 0.0001;
    CHECK(lines.draw().size() < 5, "none left of the track");

    Stage bands(CursorEffectShimmer);
    CHECK(bands.draw().size() == 6 && bands.painter.steps[0].alpha == 0.35, "five bands over a lighter dimming");
    CHECK(bands.painter.steps[1].rect == (Rect{ 170, 0, 6, 100 }) && bands.painter.steps[5].rect.x == 194, "behind the cursor");
}

void testLight() {
    TEST_CASE("light");
    Stage glow(CursorEffectGlow);
    (void)glow.draw();
    CHECK(glow.painter.glows.size() == 1 && glow.painter.glows[0].size() == 2 && glow.painter.glowScreens[0], "a halo and a core, as light");
    const Gradient &halo = glow.painter.glows[0][0];
    CHECK(halo.stops.size() == 17 && halo.stops[8].first == 0.5 && halo.stops[0].second.value.a == 0.0, "mirrored about the line");
    CHECK_NEAR((halo.from.x + halo.to.x) / 2, 200, 1e-9, "centred on it");
    const double strong = halo.stops[8].second.value.a;
    glow.f.tokens.background = { 1, 1, 1 };
    (void)glow.draw();
    CHECK(!glow.painter.glowScreens[1], "painted over a light background");
    CHECK_NEAR(glow.painter.glows[1][0].stops[8].second.value.a, strong / 2, 1e-6, "at half the strength");
}

void testSparks() {
    TEST_CASE("sparks");
    Stage s(CursorEffectParticles);
    (void)s.draw();
    CHECK(s.painter.dotted.size() == 1 && dotsIn(s.painter.dotted[0]) > 10, "sparks");
    CHECK(s.painter.dotted[0].size() == 18, "three tones in six steps");
    const std::size_t first = dotsIn(s.painter.dotted[0]);
    (void)s.draw();
    CHECK(dotsIn(s.painter.dotted[1]) == first, "the same at the same place of the track");
    s.f.tokens.background = { 1, 1, 1 };
    (void)s.draw();
    CHECK(s.painter.dotted[2][0].dots.empty(), "no halos on a light background");
    s.f.data = nullptr;
    (void)s.draw();
    CHECK(s.painter.dotted.size() == 3, "none without levels");
    CHECK(!CursorEffectModel::drawsCursor(CursorEffectParticles), "the cursor stays a line");
}

void testFire() {
    TEST_CASE("fire");
    Stage s(CursorEffectFirewall);
    s.effects.drawCursor(s.f, { 0, 0, 400, 100 }, 200.5);
    CHECK(s.painter.wall == Rect{}, "no fire before a frame of it");
    (void)s.draw();
    CHECK(s.painter.rows.size() == 1 && s.painter.glows.size() == 1 && s.painter.glows[0].size() == 1, "a row of fires, a glow without a core");
    const HeatRow &row = s.painter.rows[0];
    CHECK(row.rect.w == static_cast<double>(row.pixelColumns) / 2 && row.rect.x * 2 == std::floor(row.rect.x * 2), "on whole pixels");
    CHECK(row.rect.right() > 200 && row.rect.right() < 260, "ends at the cursor's fire");
    CHECK(CursorEffectModel::drawsCursor(CursorEffectFirewall), "it is the cursor");
    s.effects.drawCursor(s.f, { 0, 5, 400, 100 }, 200.5);
    CHECK(s.painter.wall.y == 5 && s.painter.wall.x < 200.5 && s.painter.wall.right() > 200.5, "stands on the line");
}

void testCracks() {
    TEST_CASE("cracks");
    Stage s(CursorEffectEarthcrusher);
    (void)s.draw();
    CHECK(s.painter.scorched.size() == 1 && s.painter.crackImages == 1, "scorched");
    const ScorchPlan &plan = s.painter.scorched[0];
    CHECK(plan.zone.right() == 200 && plan.zone.w >= 20 && plan.zone.w <= 40, "just behind the cursor");
    CHECK(plan.maskTo == 400 && plan.maskFrom >= 320 && plan.maskFrom <= 360, "through the waveform there");
    CHECK(plan.tile.x == 0, "the cracks stay put on the track");
    (void)s.draw();
    CHECK(s.painter.crackImages == 1, "its images are made once");
    s.f.tokens.accent = { 0.2f, 0.4f, 0.9f };
    (void)s.draw();
    CHECK(s.painter.crackImages == 2, "and for another colour");
    s.effects.drawCursor(s.f, { 0, 5, 400, 100 }, 200.5);
    CHECK(s.painter.passes.size() == 3 && s.painter.line.front().y == 5 && s.painter.line.back().y == 105, "a jagged line over the height");
    s.picture.drop();
    (void)s.draw();
    CHECK(s.painter.scorched.size() == 3, "no waveform, nothing to crack");

    // The view made narrower by hand: the waveform is drawn at 300 points
    // from masks 800 pixels wide
    Stage live(CursorEffectEarthcrusher);
    live.show(300, true);
    live.f.width = 300;
    (void)live.draw();
    const ScorchPlan &cut = live.painter.scorched[0];
    CHECK(cut.maskTo == 400, "the cursor is at the same column of the masks");
    CHECK_NEAR(cut.maskRect.right(), 150.0, 1e-9, "where that column is drawn");
}

}  // namespace

int main() {
    testDimming();
    testMoving();
    testLight();
    testSparks();
    testFire();
    testCracks();
    return testsupport::summarize("CursorEffectModelTests");
}
