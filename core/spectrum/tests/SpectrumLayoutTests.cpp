//
//  SpectrumLayoutTests.cpp
//
//  Axis, scale, bars and curve one by one; how they come together is in
//  SpectrumPictureTests.
//

#include "common/tests/Fakes.h"
#include "spectrum/SpectrumLayout.h"
#include "common/tests/Check.h"

using namespace jl::spectrum;

namespace {
constexpr FrequencyAxis kLog{FreqScaleLog, 20, 20000};

std::string textsOf(const std::vector<AxisLabel>& labels) {
    std::string out;
    for (const AxisLabel& l : labels) out += l.text + (l.decade ? "! " : " ");
    return out;
}
std::string textsOf(const std::vector<DbGuide>& guides) {
    std::string out;
    for (const DbGuide& g : guides) out += g.text + " ";
    return out;
}
int cubicsIn(const jl::Path& path) {
    return static_cast<int>(std::ranges::count(path, jl::PathSegment::Kind::Cubic, &jl::PathSegment::kind));
}
}

TEST(axisGoesBothWays) {
    for (const int scale : {FreqScaleLog, FreqScaleLinear, FreqScaleSoftLog}) {
        const FrequencyAxis axis{scale, 20, 20000};
        CHECK_NEAR(axis.fractionOf(20), 0, 1e-12);
        CHECK_NEAR(axis.fractionOf(20000), 1, 1e-12);
        for (const double hz : {31.5, 440.0, 9999.0}) CHECK_NEAR(axis.hzAt(axis.fractionOf(hz)), hz, 1e-6);
    }
    CHECK_NEAR(kLog.fractionOf(200), 1.0 / 3, 1e-12);
}

TEST(axisStopsAtHalfTheRate) {
    DisplaySettings d;
    d.axisMinHz = 20;
    d.axisMaxHz = 24000;
    CHECK_EQ(frequencyAxis(d, 96000).maxHz, 24000.0);
    CHECK_EQ(frequencyAxis(d, 22050).maxHz, 11025.0);
    CHECK_EQ(frequencyAxis(d, 0).maxHz, 22050.0);      // not known yet
    d.axisMinHz = 5000;
    CHECK_EQ(frequencyAxis(d, 8000).minHz, 3999.0);    // never empty
    d.nyquistCap = false;
    CHECK_EQ(frequencyAxis(d, 8000).maxHz, 24000.0);
}

TEST(gridLines) {
    CHECK_EQ(frequencyTicks(kLog, 100).size(), 28u);
    CHECK_EQ(frequencyTicks(kLog, 100).front(), 20.0);
    CHECK_EQ(frequencyTicks(kLog, 100).back(), 20000.0);
    CHECK_EQ(frequencyTicks(kLog, 480).size(), 31u);   // 1.5x: 150, 1.5k, 15k
    CHECK_EQ(frequencyTicks(kLog, 1200).size(), 37u);  // and 1.25x, 1.75x
    CHECK(frequencyTicks(kLog, 1).empty());
    const std::vector<double> linear = frequencyTicks({FreqScaleLinear, 20, 20000}, 500);
    CHECK_EQ(linear.size(), 10u);
    CHECK_EQ(linear.front(), 2000.0);
    CHECK(isDecade(1000));
    CHECK(isDecade(100));
    CHECK(!isDecade(1500));
    CHECK_EQ(tickText(63), "63");
    CHECK_EQ(tickText(1000), "1k");
    CHECK_EQ(tickText(12500), "12.5k");
}

TEST(labelsKeepTheirDistance) {
    jl::FixedTextMeasurer text(6, 12);
    CHECK_EQ(textsOf(frequencyLabels(kLog, frequencyTicks(kLog, 70), 70, false, text)), "100! 10k! ");
    CHECK_EQ(textsOf(frequencyLabels(kLog, frequencyTicks(kLog, 400), 400, false, text)), "100! 1k! 10k! 20 50 200 500 2k 5k ");
    // As many in an upright panel have more room.
    CHECK(frequencyLabels(kLog, frequencyTicks(kLog, 400), 400, true, text).size() > 10);
    for (const AxisLabel& l : frequencyLabels(kLog, frequencyTicks(kLog, 300), 300, false, text)) {
        CHECK(l.start >= 0);
        CHECK(l.start + l.size.w <= 300);
    }
}

TEST(levelLines) {
    CHECK_EQ(textsOf(dbGuides(0, 60)), "0 dB -10 -20 -30 -40 -50 ");
    CHECK_EQ(textsOf(dbGuides(-13, 60)), "-20 dB -30 -40 -50 -60 -70 ");
    CHECK_EQ(textsOf(dbGuides(0, 120)), "0 dB -20 -40 -60 -80 -100 ");
    CHECK(dbGuides(0, 0).empty());
    CHECK_NEAR(levelOf({-30, ""}, 0, 60), 0.5, 1e-7);
    jl::FixedTextMeasurer narrow(5), wide(10);
    CHECK_EQ(dbColumnWidth(0, 60, narrow), 42.0);
    CHECK_EQ(dbColumnWidth(-13, 60, wide), 68.0);      // "-20 dB"
}

TEST(barsOnDevicePixels) {
    const auto spans = barSpans(7, 50, 10, 2);
    CHECK_EQ(spans.size(), 7u);
    for (std::size_t i = 0; i < spans.size(); ++i) {
        CHECK_EQ(spans[i].offset * 2, std::round(spans[i].offset * 2));
        CHECK_EQ(spans[i].thickness * 2, std::round(spans[i].thickness * 2));
        if (i) CHECK(spans[i].offset >= spans[i - 1].offset + spans[i - 1].thickness + 0.5);   // the gap is there
    }
    CHECK_EQ(barSpans(2, 20, 0, 1)[1].offset, 10.0);
    CHECK_EQ(barSpans(2, 20, 0, 1)[0].thickness, 10.0);
    for (const BarSpan& s : barSpans(100, 50, 50, 1)) CHECK_EQ(s.thickness, 1.0);   // two on one pixel, no gap
    for (const BarSpan& s : barSpans(10, 20, 80, 2)) CHECK_EQ(s.thickness, 1.0);    // a gap leaves a point of the bar
    CHECK_EQ(barSpans(2, 20, 0, 0)[0].thickness, 10.0);   // no scale known
}

// Levels need a panel longer than a limit, frequencies one that reaches
// further across.
TEST(scalesNeedRoom) {
    jl::FixedTextMeasurer text(6, 12);
    ViewSettings lying, upright;
    upright.vertical = true;
    const auto room = [&](const ViewSettings& v, double w, double h) {
        const AxisRoom r = axisRoom(v, {w, h}, text);
        return std::string(r.db ? "levels " : "") + (r.frequency ? "frequencies " : "") + (r.length < (v.vertical ? h : w) ? "shorter" : "whole");
    };
    CHECK_EQ(room(lying, 81, 51), "levels frequencies shorter");
    CHECK_EQ(room(lying, 80, 51), "frequencies whole");
    CHECK_EQ(room(lying, 81, 50), "levels shorter");
    CHECK_EQ(room(upright, 81, 51), "levels frequencies shorter");
    CHECK_EQ(room(upright, 81, 50), "frequencies whole");
    CHECK_EQ(room(upright, 80, 51), "levels shorter");
}

TEST(barLabelsShareLanes) {
    BarLabels labels;
    labels.labels.assign(20, {"1k25", {24, 12}});
    labels.widest = 24;
    labels.highest = 12;
    CHECK_EQ(barLabelLanes(labels, 600, 200, false).lanes, 1);
    CHECK_EQ(barLabelLanes(labels, 600, 200, false).stride, 1u);
    CHECK_EQ(barLabelLanes(labels, 300, 200, false).lanes, 2);
    CHECK_EQ(barLabelLanes(labels, 300, 200, false).stride, 1u);
    CHECK_EQ(barLabelLanes(labels, 300, 60, false).lanes, 1);   // too low for two
    CHECK_EQ(barLabelLanes(labels, 300, 60, false).stride, 2u);
    CHECK_EQ(barLabelLanes(labels, 100, 200, false).stride, 3u);
    CHECK_EQ(barLabelLanes(labels, 300, 90, false).lanes, 2);
    CHECK_EQ(barLabelLanes(labels, 300, 89, false).lanes, 1);
    CHECK_EQ(barLabelLanes(labels, 200, 160, true).lanes, 2);
    CHECK_EQ(barLabelLanes(labels, 200, 159, true).lanes, 1);
    const auto placed = placeBarLabels(labels, {2, 1, 12}, 300, false);
    CHECK(placed.size() >= 18);
    CHECK_EQ(placed[0].start, 0.0);
    CHECK_EQ(placed[1].lane, 1);
}

TEST(curveStaysBetweenItsPoints) {
    const Plot plot{.origin = {10, 20}, .length = 100, .height = 50};
    const std::vector<float> levels = {0.2f, 0.9f, 0.9f, 0.1f, 2.0f};
    const jl::Path path = curveLine(plot, levels);
    CHECK_EQ(cubicsIn(path), 6);
    CHECK(path.front().a == (jl::Point{10, plot.at(0, 0.2f).y}));
    CHECK_EQ(path.back().c.x, 110.0);
    CHECK_EQ(path.back().c.y, 70.0);      // 2 is 1
    for (std::size_t i = 1; i < path.size(); ++i) {
        const double from = i == 1 ? path[0].a.y : path[i - 1].c.y, to = path[i].c.y;
        for (const double y : {path[i].a.y, path[i].b.y}) {
            CHECK(y >= std::min(from, to) - 1e-9);
            CHECK(y <= std::max(from, to) + 1e-9);
        }
    }
    CHECK(curveArea(plot, levels).back().kind == jl::PathSegment::Kind::Close);
    CHECK(curveLine(plot, {}).empty());
    CHECK(curveArea(plot, {}).empty());
}

TEST(curveLeavesTheFloorOut) {
    const Plot plot{.length = 100, .height = 50};
    CHECK(curveLine(plot, {0, 0, 0}).empty());
    CHECK(curveLine(plot, {0.0009f, 0.0009f, 0.0009f}).empty());
    CHECK_EQ(cubicsIn(curveArea(plot, {0, 0, 0})), 4);
    // Silence, a peak, silence, a peak: two parts.
    const jl::Path path = curveLine(plot, {0, 0, 1, 0, 0, 0, 1, 0});
    CHECK_EQ(std::ranges::count(path, jl::PathSegment::Kind::Move, &jl::PathSegment::kind), 2);
    CHECK_EQ(cubicsIn(path), 4);
}

TEST(uprightPlotsSwapTheAxes) {
    const Plot plot{.origin = {1, 2}, .length = 100, .height = 50, .upright = true};
    CHECK((plot.at(0.5, 1) == jl::Point{51, 52}));
    CHECK((plot.rect() == jl::Rect{1, 2, 50, 100}));
    CHECK((barRect(plot, {10, 5}, 0.5) == jl::Rect{1, 12, 25, 5}));
    CHECK((peakRect(plot, {10, 5}, 0.5) == jl::Rect{26, 12, 2, 5}));
}
