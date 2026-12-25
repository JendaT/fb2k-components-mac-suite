//
//  TopRowTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/TopRow.h"

using namespace jl;
using namespace jl::shell;

namespace {

ShellPlan plan(bool sidebar, bool inspector, bool band) {
    ShellPlan p;
    p.sidebarShown = sidebar;
    p.inspectorShown = inspector;
    if (band) {
        p.seekbar = Region{"wave"};
        p.seekbarEdge = Edge::Top;
    }
    return p;
}

/// Compact on macOS 27: buttons 14 pt, the zoom button ending at 69, 23.
TopRowFacts compactFacts() {
    TopRowFacts f;
    f.compact = true;
    f.safeTop = 32;
    f.zoomButton = {55, 9, 14, 14};
    f.sidebarPages = f.middlePages = f.inspectorPages = true;
    return f;
}

std::string text(const TopRowColumn& c) {
    const auto n = [](double v) { return std::to_string(static_cast<int>(v)); };
    return n(c.notches.leading.width) + "x" + n(c.notches.leading.depth) + " " + n(c.notches.trailing.width) + "x" +
           n(c.notches.trailing.depth) + " " + n(c.leadingReserve) + "/" + n(c.trailingReserve) + (c.holdsButton ? " button" : "");
}

const std::string kNothing = "0x0 0x0 0/0";

}  // namespace

TEST(standardHasNoRow) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.compact = false;
    for (const bool band : {false, true}) {
        f.bandBuilt = band;
        const TopRowLayout l = row.update(plan(true, true, band), f);
        CHECK(!l.compact && !l.heightChanges && !l.columnsTop && !l.buttonInBand && !l.log);
        CHECK_EQ(l.strip + l.lightsRoom, 0.0);
        CHECK_EQ(text(l.sidebar) + text(l.middle) + text(l.inspector), kNothing + kNothing + kNothing);
        CHECK(l.band == Notches{});
    }
}

TEST(columnsWithoutABand) {
    TopRow row;
    const TopRowLayout l = row.update(plan(true, true, false), compactFacts());
    CHECK(l.compact && l.heightChanges && l.columnsTop && !l.buttonInBand);
    CHECK_EQ(l.strip, 0.0);
    CHECK_EQ(l.lightsRoom, 69.0);
    CHECK_EQ(l.buttonHeight, 24.0);
    CHECK_EQ(text(l.sidebar), "69x23 0x0 77/0");
    CHECK_EQ(text(l.middle), kNothing);
    CHECK_EQ(text(l.inspector), "0x0 58x36 0/66 button");
    CHECK(l.sidebar.corners == notchedContentCorners(kRadius, l.sidebar.notches.leading, {}, kHeaderHeight));
    CHECK_EQ(l.inspector.corners.trailing, 12.0);
    CHECK_EQ(l.log.value(), "compact top row: columns at 8 pt, window buttons' room 69 pt in the sidebar header, shell button in the "
                            "inspector header, notches 69x23 and 58x36");
    CHECK(row.compact());
    CHECK_EQ(row.lightsRoom(), 69.0);
    const TopRowLayout again = row.update(plan(true, true, false), compactFacts());
    CHECK(!again.heightChanges && !again.log);
}

TEST(theFirstAndLastVisibleColumn) {
    TopRow row;
    const TopRowLayout right = row.update(plan(false, true, false), compactFacts());
    CHECK_EQ(text(right.sidebar), kNothing);
    CHECK_EQ(text(right.middle), "69x23 0x0 77/0");
    CHECK_EQ(text(right.inspector), "0x0 58x36 0/66 button");
    // One column gets both, as deep as the deeper one.
    const TopRowLayout one = row.update(plan(false, false, false), compactFacts());
    CHECK_EQ(text(one.middle), "69x36 58x36 77/66 button");
    CHECK_EQ(text(one.inspector), kNothing);
    CHECK(one.log.value().ends_with("in the middle column header, shell button in the middle column header, notches 69x36 and 58x36"));
    TopRowFacts none = compactFacts();
    none.middlePages = none.sidebarPages = false;
    const TopRowLayout l = row.update(plan(true, false, false), none);
    CHECK_EQ(l.log.value(), "compact top row: columns at 8 pt, window buttons' room 69 pt in the no header, shell button in the no "
                            "header, notches none and none");
}

TEST(aTopBand) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.bandBuilt = true;
    const TopRowLayout l = row.update(plan(true, true, true), f);
    CHECK(l.compact && l.heightChanges && !l.columnsTop && l.buttonInBand);
    CHECK_EQ(l.strip, 24.0);
    CHECK_EQ(row.strip(), 24.0);
    CHECK_EQ(l.buttonHeight, 20.0);
    CHECK_EQ(l.buttonCentre, 8.0);
    CHECK((l.band == Notches{{69, 24}, {58, 24}}));
    CHECK_EQ(text(l.sidebar) + text(l.middle) + text(l.inspector), kNothing + kNothing + kNothing);
    CHECK_EQ(l.log.value(), "compact top row: top band with a 24 pt strip, shell button in the strip, notches 69x24 and 58x24");
    // Before the band is there, its strip is kept but nothing sits in it.
    f.bandBuilt = false;
    const TopRowLayout unbuilt = row.update(plan(true, true, true), f);
    CHECK(!unbuilt.buttonInBand && unbuilt.band == Notches{} && unbuilt.strip == 24);
    CHECK_EQ(unbuilt.buttonHeight, 24.0);
}

TEST(aNewStripChangesTheHeightsUnderCompact) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.bandBuilt = true;
    (void)row.update(plan(true, true, false), f);
    const ShellPlan band = plan(true, true, true);
    CHECK(row.update(band, f).heightChanges);
    CHECK(!row.update(band, f).heightChanges);
    f.safeTop = 38.5;
    const TopRowLayout taller = row.update(band, f);
    CHECK(taller.heightChanges);
    CHECK_EQ(taller.strip, 31.0);
    // Nothing measured now: the strip stays.
    f.safeTop = 0;
    const TopRowLayout unmeasured = row.update(band, f);
    CHECK(!unmeasured.heightChanges);
    CHECK_EQ(unmeasured.strip, 31.0);
    CHECK(row.update(plan(true, true, false), f).heightChanges);
}

TEST(largeCorners) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.radius = kRadiusLarge;
    const TopRowLayout l = row.update(plan(true, true, false), f);
    CHECK_EQ(l.sidebar.corners.leading, 18.0);
    CHECK_EQ(l.inspector.corners.trailing, 18.0);
}

TEST(fullScreenKeepsTheWindowsStrip) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.bandBuilt = true;
    f.safeTop = 38.5;
    f.zoomButton = {55, 13, 14, 14};
    const ShellPlan p = plan(true, true, true);
    CHECK_EQ(row.update(p, f).strip, 31.0);
    f.fullScreen = true;
    f.safeTop = 0;
    f.zoomButton = {500, 500, 14, 14};
    const TopRowLayout l = row.update(p, f);
    CHECK(!l.heightChanges);
    CHECK_EQ(l.strip, 31.0);
    CHECK_EQ(l.buttonCentre, 12.0);
    CHECK_EQ(l.lightsRoom, 0.0);
    CHECK_EQ(l.log.value(), "compact top row: top band with a 31 pt strip, shell button in the strip, notches none and 58x30 (full screen)");
    const TopRowLayout columns = row.update(plan(true, false, false), f);
    CHECK_EQ(text(columns.sidebar), kNothing);
    CHECK_EQ(text(columns.middle), "0x0 58x36 0/66 button");
}

TEST(beforeAnyMeasurement) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.safeTop = 0;
    f.zoomButton = {};
    f.bandBuilt = true;
    const ShellPlan p = plan(true, true, true);
    CHECK_EQ(row.stripFor(p, true), 24.0);
    CHECK_EQ(row.stripFor(p, false), 0.0);
    CHECK_EQ(row.stripFor(plan(true, true, false), true), 0.0);
    const TopRowLayout l = row.update(p, f);
    CHECK_EQ(l.buttonCentre, 12.0);  // the strip's middle
    CHECK(l.band.leading.empty());
}

TEST(hiddenButtonsNeedNoRoom) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.buttonsHidden = true;
    const TopRowLayout l = row.update(plan(true, true, false), f);
    CHECK_EQ(text(l.sidebar), kNothing);
    CHECK_EQ(l.lightsRoom, 0.0);
}

TEST(hiddenButtonsDontMoveTheCornerButton) {
    TopRow row;
    TopRowFacts f = compactFacts();
    f.bandBuilt = true;
    const ShellPlan p = plan(true, true, true);
    CHECK_EQ(row.update(p, f).buttonCentre, 8.0);
    f.buttonsHidden = true;
    f.zoomButton = {55, 20, 14, 14};
    CHECK_EQ(row.update(p, f).buttonCentre, 8.0);
}

TEST(goingAwayIsLoggedOnce) {
    TopRow row;
    TopRowFacts f = compactFacts();
    const ShellPlan p = plan(true, true, false);
    (void)row.update(p, f);
    f.compact = false;
    f.yielded = true;
    const TopRowLayout l = row.update(p, f);
    CHECK(l.heightChanges);
    CHECK_EQ(l.log.value(), "top row: below the titlebar (compact yielded)");
    CHECK(!row.update(p, f).log);
    f.yielded = false;
    CHECK_EQ(row.update(p, f).log.value(), "top row: below the titlebar");
}
