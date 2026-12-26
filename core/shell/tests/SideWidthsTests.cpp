//
//  SideWidthsTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "shell/tests/FakeColumns.h"

using namespace jl;
using namespace jl::shell;

namespace {

struct Fixture : FakeColumns, Log {
    ShellConfig config{makeMemorySettings()};
    ManualExecutor executor;
    std::unique_ptr<SideWidthState> state;

    explicit Fixture(bool tabs = false) { state = std::make_unique<SideWidthState>(*this, config, *this, executor, tabs); }
    void line(std::string_view text) override { add("[" + std::string(text) + "]"); }
    void store(int sidebarWidth, int inspectorWidth) {
        config.saveInt(keys::kSidebarWidth, sidebarWidth);
        config.saveInt(keys::kInspectorWidth, inspectorWidth);
    }
    std::string stored() {
        return std::to_string(config.loadInt(keys::kSidebarWidth, 0)) + " " + std::to_string(config.loadInt(keys::kInspectorWidth, 0));
    }
    void drag(double sidebarWidth, double inspectorWidth) {
        sidebar.width = sidebarWidth;
        inspector.width = inspectorWidth;
        state->resized(true);
    }
};

}  // namespace

TEST(sidesAndColumns) {
    CHECK(sideOf(Column::Sidebar) == Side::Sidebar && sideOf(Column::Inspector) == Side::Inspector);
    CHECK(!sideOf(Column::Middle) && !sideOf(Column::None));
    for (const Side side : kSides) CHECK(sideOf(columnOf(side)) == side);
    CHECK_EQ(metricsOf(Side::Sidebar).initial, 240.0);
    CHECK_EQ(metricsOf(Side::Inspector).initial, 280.0);
}

TEST(theWidthASideGets) {
    Fixture f;
    CHECK_EQ(f.state->wanted(Side::Sidebar), 240.0);
    CHECK_EQ(f.state->wanted(Side::Inspector), 280.0);
    f.store(260, 900);
    CHECK_EQ(f.state->wanted(Side::Sidebar), 260.0);
    CHECK_EQ(f.state->wanted(Side::Inspector), 380.0);
    f.state->setHolding(Column::Sidebar);
    CHECK(f.state->holding() == Column::Sidebar);
    CHECK_EQ(f.state->wanted(Side::Sidebar), 320.0);
    CHECK_EQ(f.state->remembered(Side::Sidebar, false), 260.0);
    CHECK_EQ(f.state->wanted(Side::Inspector), 380.0);
    f.store(0, 0);
    f.state->setHolding(Column::Inspector);
    CHECK_EQ(f.state->wanted(Side::Sidebar), 240.0);
    CHECK_EQ(f.state->wanted(Side::Inspector), 320.0);
    f.state->setHolding(Column::Middle);
    CHECK_EQ(f.state->wanted(Side::Inspector), 280.0);
}

TEST(aReplacedSideKeepsItsWidth) {
    Fixture f;
    f.store(260, 300);
    f.sidebar.width = 211.5;  // fitted into a narrow window, or dragged and not saved yet
    CHECK_EQ(f.state->replacementWidth(Side::Sidebar), 211.5);
    f.sidebar.shown = false;
    CHECK_EQ(f.state->replacementWidth(Side::Sidebar), 260.0);
    f.inspector.there = false;
    CHECK_EQ(f.state->replacementWidth(Side::Inspector), 300.0);
    f.state->setHolding(Column::Inspector);
    CHECK_EQ(f.state->replacementWidth(Side::Inspector), 320.0);
}

TEST(theFirstWidths) {
    Fixture f;
    f.store(260, 300);
    CHECK(!f.state->ready());
    f.state->windowReady();
    CHECK(f.state->ready());
    CHECK_EQ(f.take(), "layout sidebar260 inspector300 [initial widths applied: sidebar 260, inspector 300 (split width 1184)]");
    // Once only.
    f.state->resized(false);
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
}

TEST(theFirstWidthsAreFitted) {
    Fixture f;
    f.store(320, 380);
    f.split = 900;
    f.state->windowReady();
    CHECK_EQ(f.take(), "layout sidebar261 inspector302 [initial widths applied: sidebar 261, inspector 302 (split width 900)]");
}

TEST(onlySidesThatShowGetAWidth) {
    Fixture f;
    f.inspector.shown = false;
    f.state->windowReady();
    CHECK_EQ(f.take(), "layout sidebar240 [initial widths applied: sidebar 240, inspector 0 (split width 1184)]");
    Fixture none;
    none.sidebar.there = none.inspector.shown = false;
    none.state->windowReady();
    CHECK_EQ(none.take(), "layout");
    // Settled all the same: a side shown later has its own way.
    none.inspector.shown = true;
    none.state->resized(false);
    none.executor.runAll();
    CHECK_EQ(none.take(), "");
}

TEST(tooNarrowAtFirst) {
    Fixture f;
    f.split = 755;  // the least is 756
    f.state->resized(false);
    f.executor.runAll();
    CHECK_EQ(f.take(), "");  // not before the window point
    f.state->windowReady();
    CHECK_EQ(f.take(), "layout");
    f.state->resized(false);
    f.state->resized(false);
    CHECK_EQ(f.take(), "");  // one turn later, once
    f.executor.runAll();
    CHECK_EQ(f.take(), "layout");
    f.split = 756;
    f.state->resized(false);
    f.executor.runAll();
    CHECK_EQ(f.take(), "layout sidebar200 inspector220 [initial widths applied: sidebar 200, inspector 220 (split width 756)]");
}

TEST(aDragBeforeTheFirstWidthsSettlesThem) {
    Fixture f;
    f.split = 600;
    f.state->windowReady();
    f.drag(230, 250);
    f.split = 1184;
    f.state->resized(false);
    f.executor.runAll();
    CHECK_EQ(f.take(), "layout");
}

TEST(goneFromTheWindowMeanwhile) {
    Fixture f;
    f.window = false;
    f.state->windowReady();
    CHECK_EQ(f.take(), "layout");
    f.window = true;
    f.state->resized(false);
    f.state.reset();
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
}

TEST(aDragIsRememberedOnceItEnds) {
    Fixture f;
    f.state->windowReady();
    f.take();
    f.drag(250, 280);
    f.executor.advance(Millis(200));
    f.drag(251.5, 280);
    f.executor.advance(Millis(299));
    CHECK_EQ(f.stored(), "0 0");
    f.executor.advance(Millis(1));
    CHECK_EQ(f.stored(), "252 280");
    CHECK_EQ(f.take(), "[widths remembered: sidebar 252 inspector 280]");
    // The button held still: not while the mouse tracks.
    f.executor.setTracking(true);
    f.drag(260, 280);
    f.executor.advance(Millis(1000));
    CHECK_EQ(f.stored(), "252 280");
    f.executor.setTracking(false);
    f.executor.advance(Millis(0));
    CHECK_EQ(f.stored(), "260 280");
}

TEST(aSideAtItsUsualMinimumIsRemembered) {
    Fixture f;
    f.store(260, 300);
    f.drag(200, 220);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "200 220");
    CHECK_EQ(f.take(), "[widths remembered: sidebar 200 inspector 220]");
    // Nor does the other side's hold on the controls matter.
    f.store(260, 300);
    f.state->setHolding(Column::Inspector);
    f.inspector.minimum = 320;
    f.drag(200, 320);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "200 300");
}

TEST(theViewStaysUntilTheWidthsAreSaved) {
    Fixture f;
    f.drag(250, 280);
    CHECK_EQ(f.life.use_count(), 2);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.life.use_count(), 1);
    CHECK_EQ(f.stored(), "250 280");
}

TEST(aHiddenSideKeepsWhatIsStored) {
    Fixture f;
    f.store(210, 230);
    f.inspector.shown = false;
    f.drag(250, 300);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "250 230");
    CHECK_EQ(f.take(), "[widths remembered: sidebar 250]");
}

TEST(theControlsMinimumIsNotAWidthOfTheUser) {
    Fixture f;
    f.store(210, 230);
    f.state->setHolding(Column::Inspector);
    f.inspector.minimum = 320;
    f.drag(250, 320.5);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "250 230");
    f.drag(250, 321);  // wider than that: dragged
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "250 321");
    f.store(210, 230);
    f.sidebar.shown = false;
    f.take();
    f.drag(250, 320);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "210 230");
    CHECK_EQ(f.take(), "");
}

TEST(tabsModeRemembersNothing) {
    Fixture f(true);
    f.store(300, 300);
    f.state->setHolding(Column::Sidebar);
    CHECK_EQ(f.state->wanted(Side::Sidebar), 240.0);
    f.state->windowReady();
    CHECK_EQ(f.take(), "layout sidebar240 inspector280 [initial widths applied: sidebar 240, inspector 280 (split width 1184)]");
    f.drag(260, 260);
    f.executor.advance(Millis(300));
    CHECK_EQ(f.stored(), "300 300");
}

TEST(aDragSettlesTheWidthsInTabsModeToo) {
    Fixture f(true);
    f.split = 600;
    f.state->windowReady();
    f.drag(230, 250);
    f.split = 1184;
    f.state->resized(false);
    f.executor.runAll();
    CHECK_EQ(f.take(), "layout");
}
