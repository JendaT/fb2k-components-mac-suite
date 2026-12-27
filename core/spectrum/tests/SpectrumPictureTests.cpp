//
//  SpectrumPictureTests.cpp
//
//  The picture of each scene in Scenes.h against fixtures/drawing.txt, which
//  the Mac's own view wrote while it still drew by itself; and what is easier
//  to see one by one.
//

#include "spectrum/SpectrumPicture.h"
#include <sstream>
#include "spectrum/tests/Recorded.h"
#include "spectrum/tests/Scenes.h"
#include "spectrum/tests/TextCanvas.h"

using namespace jl::spectrum;

namespace {
struct Panel {
    explicit Panel(const scenes::Scene& s) : scene(s), store(scenes::settingsOf(s)) {
        picture.apply(getViewSettings(*store));
        picture.setTransparent(s.transparent);
        picture.setFollowsHost(s.followsHost);
        if (s.sampleRate > 0) picture.setSampleRate(s.sampleRate);
        show(s.count);
    }
    void show(int count) {
        const scenes::Levels l = scenes::levels(count, scene.side);
        picture.setLevels(l.bars, l.shadow, l.peaks, l.side);
    }
    void set(const std::string& key, std::int64_t value) {
        store->setInt("foo_jl_spectrum." + key, value);
        picture.apply(getViewSettings(*store));
    }
    std::string drawing() {
        std::string out;
        drawn::TextCanvas canvas(out);
        picture.draw(canvas, {.panel = scene.size, .scale = scene.scale, .hostIsDark = scene.hostIsDark, .mouse = scene.mouse, .now = now});
        return out;
    }

    scenes::Scene scene;
    std::unique_ptr<jl::SettingsStore> store;
    double now = 0;
    SpectrumPicture picture{std::make_shared<drawn::SizedText>()};
};

bool has(const std::string& text, std::string_view part) { return text.find(part) != std::string::npos; }

// Where the box of the readout is.
jl::Rect readoutBox(const std::string& drawing) {
    jl::Rect box;
    const std::size_t at = drawing.find(" rounded ");
    CHECK(at != std::string::npos);
    if (at != std::string::npos) std::istringstream(drawing.substr(at + 9)) >> box.x >> box.y >> box.w >> box.h;
    return box;
}
}

TEST(drawingAsRecorded) {
    std::string text;
    for (const scenes::Scene& scene : scenes::all()) text += "scene " + scene.name + "\n" + Panel(scene).drawing();
    // The live curve had round joins, which Canvas has no word for. A curve
    // without corners looks the same with others.
    record::compareWithFile(JL_FIXTURES "/drawing.txt", text, [](std::string line) {
        const std::size_t at = line.find(" round path");
        return at == std::string::npos ? line : line.erase(at, 6);
    });
}

TEST(readoutTexts) {
    CHECK_EQ(readoutHz(20), "20 Hz");
    CHECK_EQ(readoutHz(702.4), "702 Hz");
    CHECK_EQ(readoutHz(1253), "1.25 kHz");
    CHECK_EQ(readoutHz(12530), "12.5 kHz");
    // Just under a kilohertz the rounding reaches it.
    CHECK_EQ(readoutHz(999.7), "1000 Hz");
    CHECK_EQ(readoutHz(9999), "10.00 kHz");
    CHECK_EQ(noteName(440), "A4 +0\u00A2");
    CHECK_EQ(noteName(702), "F5 +9\u00A2");
    CHECK_EQ(noteName(430), "A4 -40\u00A2");
    CHECK_EQ(noteName(16.35), "C0 +0\u00A2");
    CHECK_EQ(noteName(0), "");
}

TEST(barsThatFit) {
    Panel p({.name = "", .size = {400, 200}});
    CHECK_EQ(p.picture.fittingBars({400, 200}).value_or(-1), 358);   // a point each, beside the levels
    CHECK_EQ(p.picture.fittingBars({4000, 200}).value_or(-1), kMaxBarCount);
    CHECK_EQ(p.picture.fittingBars({0, 0}).value_or(-1), 16);
    p.set("draw_mode", DrawModeBars);
    CHECK(!p.picture.fittingBars({400, 200}));
    CHECK_EQ(p.picture.barsFor({400, 200}), 179);
    p.set("bar_count", kBarCountAuto);
    CHECK_EQ(p.picture.fittingBars({400, 200}).value_or(-1), 179);
    p.set("orientation", OrientationVertical);
    CHECK_EQ(p.picture.fittingBars({400, 200}).value_or(-1), 89);
    p.set("analysis", AnalysisFilterBank);
    CHECK(!p.picture.fittingBars({400, 200}));
}

// The texts of the labels are kept between frames.
TEST(barLabelsFollowTheirReasons) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"draw_mode", 0}}, .count = 6});
    const std::string first = p.drawing();
    CHECK_EQ(p.drawing(), first);
    p.show(7);
    CHECK(p.drawing() != first);
    p.show(6);
    CHECK_EQ(p.drawing(), first);
    CHECK(p.picture.setSampleRate(16000));
    CHECK(!p.picture.setSampleRate(16000));
    const std::string low = p.drawing();
    CHECK(low != first);
    p.picture.setSampleRate(44100);
    CHECK_EQ(p.drawing(), first);
    p.set("freq_scale", FreqScaleLinear);
    CHECK(p.drawing() != first);
}

TEST(clearedLevelsLeaveTheScales) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"color_mode", 1}, {"curve_style", CurveStyleLine}}, .side = true});
    CHECK(has(p.drawing(), " C "));
    p.picture.clearLevels();
    const std::string silent = p.drawing();
    CHECK(!has(silent, "Spectrum Analyzer"));
    CHECK(has(silent, "\"0 dB\""));
    CHECK(!has(silent, "width 1.75"));    // no line along the floor
}

TEST(silenceIsBelowTheScale) {
    Panel p({.name = "", .size = {360, 180}, .mouse = jl::Point{100, 100}});
    p.picture.clearLevels();
    CHECK(has(p.drawing(), "\"< -90 dB\""));
}

// The same anywhere over a bar: it shows the bar's level at its centre.
TEST(readoutOfTheBarUnderTheMouse) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"draw_mode", DrawModeBars}, {"show_db_guides", 0}}, .count = 8});
    const auto over = [&](double x) { p.scene.mouse = jl::Point{x, 100}; return p.drawing(); };
    const std::string third = over(2 * 45 + 1);
    CHECK_EQ(over(2 * 45 + 0.75 * 45), third);
    CHECK_EQ(over(3 * 45 - 1), third);
    CHECK(over(3 * 45 + 1) != third);
    CHECK(over(2 * 45 - 1) != third);
}

TEST(readoutBoxStaysInALowPlot) {
    Panel p({.name = "", .size = {360, 40}, .settings = {{"draw_mode", DrawModeBars}}, .count = 1, .mouse = jl::Point{100, 20}});
    const std::vector<float> half = {0.5f};
    p.picture.setLevels(half, half, half, {});
    const jl::Rect box = readoutBox(p.drawing());
    CHECK_EQ(box.h, 26.0);
    CHECK_EQ(box.y, 0.0);         // room for it neither above nor below the level
}

TEST(gridOpacityZeroHidesTheLabelsOfBars) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"draw_mode", DrawModeBars}}, .count = 8});
    CHECK(has(p.drawing(), "text"));
    p.set("grid_opacity", 0);
    CHECK(!has(p.drawing(), "text"));
}

// White has no hue of its own to turn, so the side channel gets some colour.
TEST(sideLineDiffersFromAWhiteTheme) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"color_mode", ColorModeDark}, {"bar_color_dark", 0xFFFFFFFF}}, .side = true});
    CHECK(has(p.drawing(), "stroke 1 1 1 1 width 1.75"));
    CHECK(has(p.drawing(), "stroke 0.45 1 1 1 width 1.5"));
}

TEST(barsLowerThanAPointAreLeftOut) {
    for (const int style : {BarStyleSolid, BarStyleGradient, BarStyleSpectrum}) {
        Panel p({.name = "", .size = {360, 100}, .settings = {{"draw_mode", DrawModeBars}, {"bar_style", style}, {"show_db_guides", 0}, {"show_freq_axis", 0}}});
        const auto with = [&](float level, float peak) {
            const std::vector<float> bars = {level, level}, none = {0, 0}, peaks = {peak, peak};
            p.picture.setLevels(bars, none, peaks, {});
            return p.drawing();
        };
        const std::string silent = with(0, 0);
        CHECK_EQ(with(0.0099f, 0), silent);
        CHECK(with(0.0101f, 0) != silent);
        CHECK_EQ(with(0, 0.0009f), silent);
        CHECK(with(0, 0.0011f) != silent);
    }
}

TEST(legendNeedsRoom) {
    const auto shown = [](double w, double h) {
        return has(Panel({.name = "", .size = {w, h}, .settings = {{"show_legend", 1}, {"show_db_guides", 0}, {"show_freq_axis", 0}}}).drawing(), "\"Live\"");
    };
    CHECK(shown(280, 120));
    CHECK(!shown(279, 120));
    CHECK(!shown(280, 119));
}

namespace {
struct Leds : Panel {
    explicit Leds(std::vector<std::pair<std::string, std::int64_t>> more = {}) : Panel(sceneWith(std::move(more))) {}
    static scenes::Scene sceneWith(std::vector<std::pair<std::string, std::int64_t>> more) {
        more.insert(more.end(), {{"draw_mode", DrawModeBars}, {"led_segments", 1}, {"show_db_guides", 0}, {"show_freq_axis", 0}, {"color_mode", 2}, {"bar_color_dark", 0xFFFFFFFF}});
        return {.name = "", .size = {100, 80}, .settings = std::move(more)};
    }
    std::string with(float level, float peak = 0, float shadow = 0) {
        const std::vector<float> bars = {level}, peaks = {peak}, shadows = {shadow};
        picture.setLevels(bars, shadows, peaks, {});
        return drawing();
    }
};
}

TEST(ledBarsEndOnASegment) {
    Leds p({{"bar_style", BarStyleSolid}, {"led_glow_ms", 0}});
    const std::string half = p.with(0.5f, 0.5f);
    CHECK(has(half, "fill 1 1 1 1 path M 1 0 L 99 0 L 99 40 L 1 40 Z"));
    CHECK_EQ(p.with(0.48f, 0.47f), half);
    CHECK(p.with(0.52f, 0.5f) != half);
    CHECK_EQ(p.with(0.5f, 0.5f, 0.9f), half);                      // no shadow
    CHECK(has(half, "fill 1 1 1 0.08 path M 1 0 L 99 0 L 99 80 L 1 80 Z"));
    p.set("led_segments", 0);
    CHECK(!has(p.with(0.5f), "0.08"));
}

TEST(ledBarsGlowAfterwards) {
    Leds p({{"led_glow_ms", 500}});
    const std::string lit = " path M 1 20 L 99 20 L 99 40 L 1 40 Z";
    p.with(0.5f);
    CHECK(!p.picture.isGlowing());
    p.now = 0.01;
    CHECK(has(p.with(0.25f), "fill 1 1 1 0.393" + lit));
    CHECK(p.picture.isGlowing());
    p.now = 0.4;
    CHECK(has(p.drawing(), "fill 1 1 1 0.158" + lit));             // the same levels, later
    CHECK(p.picture.isGlowing());
    p.now = 0.6;
    CHECK(!has(p.drawing(), lit));
    CHECK(!p.picture.isGlowing());

    p.with(0.5f);
    p.set("led_glow_ms", 0);
    p.with(0);
    CHECK(!p.picture.isGlowing());
    p.set("led_glow_ms", 1000);
    p.with(0.5f);
    p.with(0);
    CHECK(p.picture.isGlowing());
    p.set("draw_mode", DrawModeCurve);                             // nothing would end it there
    p.drawing();
    CHECK(!p.picture.isGlowing());
    p.set("draw_mode", DrawModeBars);
    p.with(0.5f);
    p.picture.clearLevels();
    p.drawing();
    CHECK(!p.picture.isGlowing());
}
