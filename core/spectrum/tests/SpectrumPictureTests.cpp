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
        picture.draw(canvas, {scene.size, scene.scale, scene.hostIsDark, scene.mouse, now});
        return out;
    }

    scenes::Scene scene;
    double now = 0;
    std::unique_ptr<jl::SettingsStore> store;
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
    p.set("slope_tenths", 0);
    p.picture.clearLevels();
    CHECK(has(p.drawing(), "\"< -90 dB\""));
}

// The slope tilts the drawing, by the bar's centre frequency, and not what the
// readout says of it: bars at the same height have other levels then.
TEST(readoutLeavesTheSlopeOut) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"draw_mode", DrawModeBars}, {"show_db_guides", 0}, {"show_freq_axis", 0},
             {"freq_scale", FreqScaleLog}, {"min_hz", 125}, {"max_hz", 8000}, {"slope_tenths", 0}}});
    const std::vector<float> half(6, 0.5f);       // an octave each: 177 Hz to 5.66 kHz
    p.picture.setLevels(half, half, half, {});
    const auto over = [&](double x) { p.scene.mouse = jl::Point{x, 100}; return p.drawing(); };
    CHECK(has(over(30), "\"-45.0 dB\"") && has(over(330), "\"-45.0 dB\""));
    p.set("slope_tenths", 20);
    CHECK(has(over(30), "\"-40.0 dB\""));         // 2.5 octaves below 1 kHz, where 2 dB per octave draw it 5 dB lower
    CHECK(has(over(330), "\"-50.0 dB\""));
}

// While the curve moves, the box stays where it is and the level holds.
TEST(readoutHoldsStill) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"slope_tenths", 0}}, .mouse = jl::Point{100, 100}});
    const auto at = [&](double now, float level) {
        const std::vector<float> flat(24, level);
        p.picture.setLevels(flat, flat, flat, {});
        p.now = now;
        return p.drawing();
    };
    const std::string loud = at(1.0, 0.9f), quiet = at(1.1, 0.2f);
    CHECK(has(loud, "\"-9.0 dB\"") && has(quiet, "\"-9.0 dB\""));
    const jl::Rect box = readoutBox(loud), then = readoutBox(quiet);
    CHECK(box.x == then.x && box.y == then.y && box.w == then.w);
    CHECK(p.picture.isReadoutSettling());
    for (double now = 1.1; now < 8; now += 0.05) at(now, 0.2f);
    CHECK(has(at(8, 0.2f), "\"-72.0 dB\""));
    CHECK(!p.picture.isReadoutSettling());

    at(9, 0.9f);
    at(9.1, 0.2f);
    CHECK(p.picture.isReadoutSettling());
    p.scene.mouse.reset();                        // gone: nothing is held, and no frames are asked for
    at(9.2, 0.2f);
    CHECK(!p.picture.isReadoutSettling());
    p.scene.mouse = jl::Point{100, 100};
    CHECK(has(at(9.3, 0.2f), "\"-72.0 dB\""));
}

// The same anywhere over a bar: it shows the bar's level at its centre. Only the box goes with the mouse.
TEST(readoutOfTheBarUnderTheMouse) {
    Panel p({.name = "", .size = {360, 180}, .settings = {{"draw_mode", DrawModeBars}, {"show_db_guides", 0}}, .count = 8});
    const auto over = [&](double x) {
        p.scene.mouse = jl::Point{x, 100};
        const std::string drawing = p.drawing();
        std::string said;                         // the crosshair and the dot, and the box's texts without their places
        for (std::size_t at = drawing.find('"'); at != std::string::npos; at = drawing.find('"', at + 1)) {
            const std::size_t end = drawing.find('"', at + 1);
            said += drawing.substr(at, end - at + 1);
            at = end;
        }
        return drawing.substr(0, drawing.find(" rounded ")) + said;
    };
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
