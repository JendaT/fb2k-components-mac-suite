//
//  SeekbarLayoutTests.cpp
//  foo_wave_seekbar_mac
//
//  Where the ruler, the gutter, the lanes, the bar and the badges go, with
//  text as wide as its characters times six.
//

#include "TestSupport.h"
#include "common/tests/Fakes.h"
#include "wave_seekbar/SeekbarLayout.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/WaveformData.h"

using namespace jl;
using namespace jl::wave_seekbar;

namespace {

// Measures through another one and counts
struct CountingMeasurer final : TextMeasurer {
    FixedTextMeasurer fixed{ 6, 12 };
    int measured = 0;
    TextMetrics measure(std::string_view t, const Font &f) override { ++measured; return fixed.measure(t, f); }
    TextSpan span(std::string_view t, const Font &f, std::size_t a, std::size_t b) override { return fixed.span(t, f, a, b); }
    std::string truncated(std::string_view t, const Font &f, double w) override { return fixed.truncated(t, f, w); }
    double wrappedHeight(std::string_view t, const Font &f, double w, int n) override { return fixed.wrappedHeight(t, f, w, n); }
};

std::string titles(const Bar &bar) {
    std::string out;
    for (const BarSegment &s : bar.segments) out += (s.groupStart ? "/" : " ") + (s.title.empty() ? "cog" : s.title);
    return out;
}

void testRects() {
    TEST_CASE("rects");
    const Rect view{ 0, 0, 600, 120 };
    layout::Scales scales;
    CHECK(layout::waveformRect(view, scales) == (Rect{ 0, 8, 600, 104 }), "only the margins");
    scales.ruler = scales.gutter = true;
    CHECK(layout::waveformRect(view, scales) == (Rect{ 0, 30, 552, 82 }), "ruler below, gutter on the right");
    CHECK(layout::rulerHeight(view, scales) == 22.0, "the ruler");
    scales.textScale = 1.5;
    CHECK(layout::waveformRect(view, scales) == (Rect{ 0, 41, 528, 71 }), "larger with the text");
    scales.textScale = 1.0;
    // Each gives way when it is tight: 62 for the ruler, 56 for the margins, 248 for the gutter
    CHECK(layout::rulerHeight({ 0, 0, 600, 61.9 }, scales) == 0.0 && layout::rulerHeight({ 0, 0, 600, 62 }, scales) == 22.0, "ruler fits from 62");
    CHECK(layout::waveformRect({ 0, 0, 247.9, 55 }, scales) == (Rect{ 0, 0, 247.9, 55 }), "all of a small view");
    CHECK(layout::waveformRect({ 0, 0, 248, 56 }, scales) == (Rect{ 0, 8, 200, 40 }), "just enough");
    scales.host.ruler = scales.host.gutter = scales.host.margins = Tri::ForceOff;
    CHECK(layout::waveformRect(view, scales) == view, "a host without any");

    CHECK(layout::cursorRect(view, { 0, 30, 552, 82 }) == (Rect{ 0, 22, 552, 98 }), "over the margins");
    CHECK(layout::designRect(view, { 0, 30, 552, 82 }, 22) == (Rect{ 0, 22, 552, 98 }), "a design's, from the ruler to the top");
    CHECK(layout::designRect({ 0, 0, 100, 10 }, { 0, 0, 100, 10 }, 22).h == 0.0, "no room above the ruler");
    CHECK(layout::cursorRect(view, { 0, 2, 552, 116 }) == (Rect{ 0, 0, 552, 120 }), "not out of the view");
}

void testLanes() {
    TEST_CASE("lanes");
    using namespace settings;
    CHECK(familyOf(StyleLayered) == Family::Layered && familyOf(99) == Family::Layered, "Layered");
    CHECK(familyOf(StyleTwoTone) == Family::Simple && familyOf(StyleGlow) == Family::Simple && familyOf(StyleHeat) == Family::Simple, "Simple");
    CHECK(familyOf(StyleSolid) == Family::Classic && familyOf(StyleHeatMap) == Family::Classic && familyOf(StyleRainbow) == Family::Classic, "Classic");
    CHECK(!usesLanes(StyleLayered) && usesLanes(StyleSolid) && usesLanes(StyleGlow), "linear scales");

    const Lanes two = lanesFor(100, 1, 2, Family::Layered);
    CHECK(two.height == 49 && two.bottom[0] == 51 && two.bottom[1] == 0 && two.centre[0] == 75.5 && two.centre[1] == 24.5 && two.amplitude == 22.5, "a gap, 2 pt inside");
    CHECK(lanesFor(100, 2, 2, Family::Simple).amplitude == 22.0, "a gap and an inset of 1 pt in pixels");
    CHECK(lanesFor(100, 1, 2, Family::Classic).height == 50 && lanesFor(100, 1, 2, Family::Classic).amplitude == 21, "no gap, 4 pt inside");
    const Lanes one = lanesFor(100, 1, 1, Family::Layered);
    CHECK(one.count == 1 && one.height == 100 && one.centre[0] == 50 && one.amplitude == 48, "one fills it");
    CHECK(lanesFor(1, 1, 2, Family::Classic).amplitude == 0, "never less than nothing");

    WaveformData mono, stereo;
    mono.channelCount = 1;
    stereo.channelCount = 2;
    CHECK(laneCount(StyleLayered, false, false, &stereo) == 2 && laneCount(StyleLayered, false, false, &mono) == 1 &&
              laneCount(StyleSolid, false, false, nullptr) == 1, "by the track");
    CHECK(laneCount(StyleTwoTone, false, false, &mono) == 2, "Simple always shows two");
    CHECK(laneCount(StyleTwoTone, true, false, &stereo) == 1 && laneCount(StyleTwoTone, false, true, &stereo) == 1, "mixed or split: one");
}

void testBar() {
    TEST_CASE("bar");
    TextSizes sizes(std::make_shared<FixedTextMeasurer>(6, 12));
    const Rect wave{ 0, 10, 600, 80 };
    const Size cog{ 13, 13 };
    const Bar all = barFor(wave, true, 8, cog, sizes);
    CHECK(titles(all) == " ‹32 ‹16 ‹ 8▾ › 16› 32›/Snap Loop/cog", titles(all).c_str());
    CHECK(all.box.right() == 594 && all.box.y == 16 && all.box.h == 18, "at the bottom right");
    CHECK(all.segments.front().rect.x == all.box.x && all.segments.back().rect.right() == all.box.right(), "filled by its segments");
    CHECK(all.segments[0].rect.w == 28 && all.segments.back().rect.w == 23, "text or icon, and 5 pt around");
    double x = all.box.x;
    for (const BarSegment &s : all.segments) {
        if (s.groupStart) x += 7;
        CHECK(s.rect.x == x, "one beside the other, groups 7 pt apart");
        x = s.rect.right();
    }
    CHECK(all.contains({ all.box.x + 1, 20 }) && !all.contains({ all.box.x - 1, 20 }), "contains");
    CHECK(!Bar{}.contains({ 0, 0 }), "no bar, nothing in it");

    const double full = all.box.w;
    CHECK(barFor({ 0, 10, full + 12, 80 }, true, 8, cog, sizes).segments.size() == all.segments.size(), "just fits");
    const Bar fewer = barFor({ 0, 10, full + 11, 80 }, true, 8, cog, sizes);
    CHECK(titles(fewer) == " ‹16 ‹ 8▾ › 16›/Snap Loop/cog", titles(fewer).c_str());
    CHECK(titles(barFor({ 0, 10, 100, 80 }, true, 8, cog, sizes)) == " cog", "the cog alone");
    CHECK(titles(barFor(wave, false, 8, cog, sizes)) == " cog", "no mixer");
    CHECK(titles(barFor(wave, false, 8, std::nullopt, sizes)) == " Controls", "a system without the icon");
    CHECK(barFor({ 0, 10, 34, 80 }, true, 8, cog, sizes).segments.empty(), "too narrow");
    CHECK(barFor({ 0, 10, 600, 23 }, true, 8, cog, sizes).segments.empty(), "too low");
    CHECK(badgeRowRight(wave, all) == all.box.x && badgeRowRight(wave, {}) == 600, "badges end at the bar");

    const auto button = zoomButtonRect(wave, 600, sizes);
    CHECK(button && *button == (Rect{ 522, 16, 72, 18 }), "Reset zoom");
    CHECK(!zoomButtonRect(wave, 77, sizes) && zoomButtonRect(wave, 78, sizes), "none without the room");
}

void testSizes() {
    TEST_CASE("sizes");
    const auto measurer = std::make_shared<CountingMeasurer>();
    TextSizes sizes(measurer);
    sizes.setSize(14);
    CHECK(sizes.scale() == 1.4 && sizes.regular().size == 14 && sizes.bold().weight == 700, "fonts");
    (void)sizes.of("0:12");
    (void)sizes.of("0:12");
    CHECK(measurer->measured == 1, "measured once");
    (void)sizes.of("0:12", sizes.bold());
    CHECK(measurer->measured == 2, "in each weight");
    sizes.setSize(12);
    (void)sizes.of("0:12");
    CHECK(measurer->measured == 3, "again in another size");
    for (int i = 0; i < 1000; ++i) (void)sizes.of(std::to_string(i));
    CHECK(sizes.of("999").w == 18, "still right after many");
}

}  // namespace

int main() {
    testRects();
    testLanes();
    testBar();
    testSizes();
    return testsupport::summarize("SeekbarLayoutTests");
}
