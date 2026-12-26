//
//  BandModelTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/BandModel.h"

using namespace jl::shell;

namespace {
const BandModel kTop{.controls = "", .seekbar = "wave", .edge = Edge::Top};
const BandModel kBar{.controls = "playback_controls", .seekbar = "wave", .edge = Edge::Bottom};
const BandModel kFooter{.controls = "playback_controls", .footer = Column::Sidebar};
}  // namespace

TEST(bandsOfAPlan) {
    ShellPlan plan;
    CHECK(!bandOn(plan, Edge::Top) && !bandOn(plan, Edge::Bottom) && !hasBand(plan, Edge::Top));
    plan.controls = Region{"playback_controls"};
    plan.controlsEdge = Edge::Bottom;
    plan.seekbar = Region{"wave"};
    plan.seekbarEdge = Edge::Bottom;
    CHECK(!bandOn(plan, Edge::Top));
    CHECK(bandOn(plan, Edge::Bottom).value().holds(kBar));
    plan.seekbarEdge = Edge::Top;
    CHECK(hasBand(plan, Edge::Top) && hasBand(plan, Edge::Bottom));
    const BandModel top = bandOn(plan, Edge::Top).value();
    CHECK(top.holds(kTop) && top.edge == Edge::Top && !top.isFooter());
    const BandModel bottom = bandOn(plan, Edge::Bottom).value();
    CHECK_EQ(bottom.controls + "|" + bottom.seekbar, "playback_controls|");
    CHECK(bottom.holds(kFooter) && !bottom.holds(kBar));
    // Controls in a footer are in no band.
    plan.controlsEdge = Edge::None;
    CHECK(!bandOn(plan, Edge::Bottom));
}

TEST(whichBandsStay) {
    ShellPlan plan;
    plan.controls = Region{"playback_controls"};
    plan.seekbar = Region{"wave"};
    plan.controlsEdge = plan.seekbarEdge = Edge::Bottom;
    const auto text = [&](const std::vector<BandModel>& there) {
        const BandChanges changes = reconcileBands(there, plan);
        std::string out;
        for (const std::size_t i : changes.remove) out += "-" + std::to_string(i) + " ";
        for (const BandModel& band : changes.create) out += (band.edge == Edge::Top ? "+top(" : "+bottom(") + band.controls + "," + band.seekbar + ") ";
        return out;
    };
    CHECK_EQ(text({}), "+bottom(playback_controls,wave) ");
    CHECK_EQ(text({kBar}), "");
    plan.seekbarEdge = Edge::Top;
    const BandModel controls{.controls = "playback_controls", .edge = Edge::Bottom};
    CHECK_EQ(text({kBar}), "-0 +top(,wave) +bottom(playback_controls,) ");
    CHECK_EQ(text({kTop, controls}), "");
    CHECK_EQ(text({controls, kTop}), "");
    CHECK_EQ(text({controls}), "+top(,wave) ");
    // The controls move to a footer: the top band stays.
    plan.controlsEdge = Edge::None;
    CHECK_EQ(text({kTop, controls}), "-1 ");
    plan.seekbar.reset();
    CHECK_EQ(text({kTop, controls}), "-0 -1 ");
}

TEST(noAnswerCountsAsPlaying) {
    CHECK(playerStopped(false));
    CHECK(!playerStopped(true) && !playerStopped(std::nullopt));
}

TEST(heights) {
    CHECK_EQ(kBar.height(20, true), 76.0);
    CHECK_EQ(kFooter.height(20, true), 76.0);
    CHECK_EQ(kTop.height(0, false), 136.0);
    CHECK_EQ(kTop.height(24, false), 160.0);
    CHECK_EQ(kTop.height(24, true), bandHeight(Edge::Top, 24, true));
    CHECK_EQ(kTop.strip(24), 24.0);
    CHECK_EQ(kTop.strip(-3), 0.0);
    CHECK_EQ(kBar.strip(24), 0.0);
    CHECK_EQ(kFooter.strip(24), 0.0);
}

TEST(idleOnlyForALoneSeekbarOnTop) {
    CHECK(kTop.idle(true) && !kTop.idle(false));
    CHECK(!kBar.idle(true) && !kFooter.idle(true));
    CHECK(!(BandModel{.controls = "c", .seekbar = "wave", .edge = Edge::Top}).idle(true));
    CHECK(!(BandModel{.controls = "c", .edge = Edge::Top}).idle(true));
}

TEST(logLines) {
    const BandStyle glass{BandSurface::LiquidGlass, kRadius, false};
    const BandStyle clear{BandSurface::LiquidGlass, kRadiusLarge, true};
    CHECK_EQ(bandStyleText(glass), "liquid glass");
    CHECK_EQ(bandStyleText(clear), "liquid glass, clear, radius 18");
    CHECK_EQ(bandStyleText({BandSurface::SolidFill, kRadiusLarge, false}), "solid fill, radius 18");
    CHECK_EQ(kBar.placedText(glass), "band: bottom bar (playback_controls, wave), liquid glass surface");
    CHECK_EQ(kTop.placedText(glass), "band: top band (wave), liquid glass surface");
    CHECK_EQ(kFooter.surfaceText(clear), "band: sidebar footer surface liquid glass, clear, radius 18");
    CHECK_EQ(kTop.notchedText(glass, true), "band: top band surface liquid glass, notched (two glass views merged)");
    CHECK_EQ(kTop.notchedText(glass, false), "band: top band surface liquid glass, not notched");
    CHECK_EQ((BandModel{.footer = Column::Middle}).name(), std::string(columnName(Column::Middle)) + " footer");
}

TEST(theIdleLabel) {
    CHECK_EQ(kIdleLabel, std::string_view("No waveform"));
    CHECK_EQ(kIdleLabelSize, 11.0);
    CHECK(!idleLabel(271, 46, 66, 14, 0.5));
    // 136 - 43.5 = 92.5: down to a whole point, too close for the lines.
    const auto narrow = idleLabel(272, 46, 66, 14, 0.5).value();
    CHECK((narrow.symbol == SlotFrame{92, 16, 14, 14}));
    CHECK_EQ(narrow.textX, 113.0);
    CHECK_EQ(narrow.textY, 16.0);
    CHECK(!narrow.lines);
    const auto wide = idleLabel(801, 47, 66, 13.5, 0.5).value();
    CHECK((wide.symbol == SlotFrame{357, 16.5, 14, 14}));
    CHECK_EQ(wide.textY, 16.0);
    CHECK(wide.lines);
    CHECK((wide.line[0] == SlotFrame{100, 23, 245, 0.5}));
    CHECK((wide.line[1] == SlotFrame{456, 23, 245, 0.5}));
    // A line needs the label to start past 130.
    CHECK(!idleLabel(347, 46, 66, 14, 1)->lines);
    CHECK(idleLabel(349, 46, 66, 14, 1)->lines);
}
