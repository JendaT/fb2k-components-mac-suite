//
//  SpectrumPictureTests.cpp
//
//  The picture of each scene in Scenes.h against fixtures/drawing.txt, which
//  the Mac's own view wrote while it still drew by itself; and what is easier
//  to see one by one.
//

#include "spectrum/SpectrumPicture.h"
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
        picture.draw(canvas, {scene.size, scene.scale, scene.hostIsDark, scene.mouse});
        return out;
    }

    scenes::Scene scene;
    std::unique_ptr<jl::SettingsStore> store;
    SpectrumPicture picture{std::make_shared<drawn::SizedText>()};
};

bool has(const std::string& text, std::string_view part) { return text.find(part) != std::string::npos; }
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
