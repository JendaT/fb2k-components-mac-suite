//
//  ControlsColumnTests.cpp
//  foo_jl_shell
//
//  Sequences of what the view is told, as one line of text. The columns
//  take a width only down to their minimum, and a raised minimum widens a
//  side once they are laid out.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "shell/ControlsColumn.h"
#include "shell/tests/FakeColumns.h"

using namespace jl;
using namespace jl::shell;

namespace {

ShellPlan planWith(Column column) {
    ShellPlan plan;
    plan.sidebar = Region{"plorg"};
    plan.inspector = {Region{"biography"}};
    plan.sidebarShown = plan.inspectorShown = true;
    plan.controls = Region{"playback_controls"};
    plan.controlsColumn = column;
    plan.controlsEdge = column == Column::None ? Edge::Bottom : Edge::None;
    return plan;
}

/// ControlsColumn asks the view through Host, which SplitColumns' fake
/// answers in part.
struct View : ControlsColumn::Host, Log {
    FakeColumns columns;
    bool resizing = false, widens = true;
    int footers = 0;

    void add(const std::string& text) { columns.add(text); }
    static std::string n(double v) { return num::fixed(v, 0); }
    double splitWidth() override { return columns.split; }
    std::optional<double> layOutWindow() override { return columns.window ? std::optional(columns.split) : std::nullopt; }
    bool has(Side side) override { return columns.has(side); }
    std::optional<double> shownWidth(Side side) override { return columns.shownWidth(side); }
    double minimum(Side side) override { return columns.minimum(side); }
    void setWidth(Side side, double width) override { columns.setWidth(side, width); }
    std::shared_ptr<void> keepAlive() override { return columns.keepAlive(); }
    void setMinimum(Side side, double minimum) override {
        columns.at(side).minimum = minimum;
        add(std::string("min-") + columnName(columnOf(side)) + n(minimum));
    }
    void layOutColumns() override {
        add("layout");
        if (!widens) return;
        for (const Side side : kSides) columns.at(side).width = std::max(columns.at(side).width, columns.at(side).minimum);
    }
    bool liveResize() override { return resizing; }
    bool canHoldFooter(Column column) override {
        const auto side = sideOf(column);
        return side ? columns.has(*side) : column == Column::Middle;
    }
    void addFooter(const ShellPlan& plan, Column column) override {
        CHECK_EQ(++footers, 1);
        add(std::string("+") + columnName(column) + "(" + plan.controls->element + ")");
    }
    void removeFooter(Column column) override {
        CHECK_EQ(--footers, 0);
        add(std::string("-") + columnName(column));
    }
    void line(std::string_view text) override { add("[" + std::string(text) + "]"); }
};

struct Fixture {
    View view;
    ShellConfig config{makeMemorySettings()};
    ManualExecutor executor;
    ShellPlan built;
    SideWidthState widths{view, config, view, executor, false};
    ControlsColumn controls{view, widths, built, view, executor};

    std::string take() { return view.columns.take(); }
    /// The shell in its window, showing `column`'s plan.
    void start(Column column) {
        built = planWith(column);
        controls.start();
        widths.windowReady();
        controls.applyMinimums(built);
        view.columns.sidebar.width = std::max(view.columns.sidebar.width, view.columns.sidebar.minimum);
        view.columns.inspector.width = std::max(view.columns.inspector.width, view.columns.inspector.minimum);
        executor.runAll();
        take();
    }
    /// An apply as the controller does it.
    void apply(const ShellPlan& target) {
        controls.leave(target, diff(built, target));
        controls.applyMinimums(target);
        controls.attach(target);
        built = target;
        view.layOutColumns();
        executor.runAll();
    }
};

}  // namespace

TEST(fromTheBarToEachColumnAndBack) {
    Fixture f;
    f.start(Column::None);
    CHECK(f.controls.footer() == Column::None);
    f.apply(planWith(Column::Sidebar));
    CHECK(f.controls.footer() == Column::Sidebar);
    CHECK(f.widths.holding() == Column::Sidebar);
    CHECK_EQ(f.take(), "min-sidebar320 +sidebar(playback_controls) layout");
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240] layout");
    f.apply(planWith(Column::Middle));
    CHECK_EQ(f.take(), "+middle(playback_controls) layout");
    f.apply(planWith(Column::Inspector));
    CHECK_EQ(f.take(), "-middle min-inspector320 +inspector(playback_controls) layout");
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-inspector min-inspector220 inspector280 [controls: inspector back to 280] layout");
}

TEST(fromOneSideToTheOther) {
    Fixture f;
    f.start(Column::Sidebar);
    f.apply(planWith(Column::Inspector));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240] min-inspector320 "
                       "+inspector(playback_controls) layout");
    CHECK_EQ(f.view.columns.sidebar.width, 240.0);
    CHECK_EQ(f.view.columns.inspector.width, 320.0);
}

TEST(fromSideToSideInANarrowWindow) {
    Fixture f;
    f.start(Column::Sidebar);
    f.view.columns.split = 860;
    f.controls.applyMinimums(f.built);
    f.view.columns.sidebar.width = f.view.columns.sidebar.minimum;
    CHECK_EQ(f.take(), "min-sidebar244");
    const ShellPlan target = planWith(Column::Inspector);
    f.controls.leave(target, diff(f.built, target));
    // 860 - 320 - 240 - 16: the sidebar counts at its own width again.
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240] min-inspector284");
}

TEST(nothingIsWidenedBeforeTheWindowIsReady) {
    Fixture f;
    f.built = planWith(Column::Sidebar);
    f.view.columns.sidebar.minimum = 320;  // a width of 240, less than that
    f.controls.start();
    f.executor.runAll();
    CHECK_EQ(f.take(), "+sidebar(playback_controls)");
}

TEST(heldFromTheStart) {
    Fixture f;
    f.config.saveInt(keys::kSidebarWidth, 260);
    f.built = planWith(Column::Sidebar);
    f.view.columns.split = 0;  // before the first layout
    f.controls.start();
    f.controls.applyMinimums(f.built);
    CHECK_EQ(f.take(), "+sidebar(playback_controls)");
    f.view.columns.split = 1184;
    f.widths.windowReady();
    f.controls.applyMinimums(f.built);
    f.view.layOutColumns();
    f.take();
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar260 [controls: sidebar back to 260] layout");
}

TEST(theUsersOwnWidthStays) {
    Fixture f;
    f.start(Column::Inspector);
    f.view.columns.inspector.width = 350;
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-inspector min-inspector220 layout");
    CHECK_EQ(f.view.columns.inspector.width, 350.0);
    // As wide as before: nothing to set.
    f.view.columns.inspector.width = 320;
    f.apply(planWith(Column::Inspector));
    f.take();
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-inspector min-inspector220 layout");
}

TEST(aWidthFromAResizeIsNotADrag) {
    Fixture f;
    f.view.columns.split = 860;
    f.view.columns.inspector.shown = false;
    f.start(Column::Sidebar);
    CHECK_EQ(f.view.columns.sidebar.minimum, 244.0);  // 860 - 320 - 280 - 16
    // Grown since: 320 is what the controls give it, though the minimum says 244.
    f.view.columns.split = 1184;
    f.view.columns.sidebar.width = 320;
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240] layout");
}

TEST(releasedInTheTurnTheWindowNarrowed) {
    Fixture f;
    f.start(Column::Sidebar);
    CHECK_EQ(f.view.columns.sidebar.width, 320.0);
    // Its minimum is still 320, though the window has room for only 244 now.
    f.view.columns.split = 860;
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240] layout");
}

TEST(aNarrowWindowGivesNoMoreThanItHas) {
    Fixture f;
    f.start(Column::None);
    f.view.columns.split = 880;
    f.apply(planWith(Column::Sidebar));
    CHECK_EQ(f.take(), "min-sidebar264 +sidebar(playback_controls) layout");  // 880 - 320 - 280 - 16
    // The inspector as wide as it is, not only as it is remembered.
    f.view.columns.inspector.width = 320;
    f.controls.applyMinimums(f.built);
    CHECK_EQ(f.take(), "min-sidebar224");
    // Hidden, it takes no room.
    ShellPlan alone = f.built;
    alone.inspectorShown = false;
    f.controls.applyMinimums(alone);
    CHECK_EQ(f.take(), "min-sidebar320");
}

TEST(aGrownWindowWidensTheSide) {
    Fixture f;
    f.view.columns.split = 800;
    f.start(Column::Sidebar);
    f.view.columns.sidebar.width = 200;
    f.view.columns.sidebar.minimum = 200;
    f.view.columns.split = 1184;
    f.controls.resized();
    f.controls.resized();
    CHECK_EQ(f.take(), "");  // one turn later, once
    f.executor.runAll();
    CHECK_EQ(f.take(), "min-sidebar320 [controls: sidebar minimum 200 -> 320 (split width 1184)] layout");
    // Where laying out doesn't widen it, its divider does.
    f.view.widens = false;
    f.view.columns.sidebar.width = f.view.columns.sidebar.minimum = 200;
    f.view.resizing = true;  // no line while the user resizes
    f.controls.resized();
    f.executor.runAll();
    CHECK_EQ(f.take(), "min-sidebar320 layout [controls: sidebar widened 200 -> 320] sidebar320");
    f.controls.resized();
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
    f.view.resizing = false;
    f.view.columns.split = 860;
    f.controls.resized();
    f.executor.runAll();
    CHECK_EQ(f.take(), "min-sidebar244 [controls: sidebar minimum 320 -> 244 (split width 860)]");
}

TEST(aResizeMattersOnlyToASideThatShows) {
    Fixture f;
    f.start(Column::Middle);
    f.view.columns.split = 700;
    f.controls.resized();
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
    f.apply(planWith(Column::Sidebar));
    f.take();
    f.view.columns.sidebar.shown = false;
    f.view.columns.split = 1184;
    f.controls.resized();
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
}

TEST(aSideTooNarrowIsWidenedOneTurnAfterTheFooterCame) {
    Fixture f;
    f.start(Column::None);
    f.view.widens = false;
    f.apply(planWith(Column::Inspector));
    CHECK_EQ(f.take(), "min-inspector320 +inspector(playback_controls) layout [controls: inspector widened 280 -> 320] inspector320");
    // Gone again by then: left alone.
    f.apply(planWith(Column::None));
    f.take();
    const ShellPlan target = planWith(Column::Sidebar);
    f.controls.leave(target, diff(f.built, target));
    f.controls.attach(target);
    f.built = target;
    const ShellPlan back = planWith(Column::Middle);
    f.controls.leave(back, diff(f.built, back));
    f.built = back;
    f.take();
    f.executor.runAll();
    CHECK_EQ(f.take(), "");
}

TEST(aHiddenSideComesBackAtItsOwnWidth) {
    Fixture f;
    f.start(Column::Sidebar);
    ShellPlan hidden = planWith(Column::None);
    hidden.sidebarShown = false;
    // Released before it folds away.
    f.controls.leave(hidden, diff(f.built, hidden));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar240 [controls: sidebar back to 240]");
    f.view.columns.sidebar.shown = false;
    f.controls.attach(hidden);
    f.built = hidden;
    CHECK_EQ(f.take(), "");
    CHECK(f.controls.footer() == Column::None);
    // Shown for the controls: they give it the remembered width later.
    f.config.saveInt(keys::kSidebarWidth, 210);
    const ShellPlan shown = planWith(Column::Sidebar);
    f.controls.leave(shown, diff(f.built, shown));
    CHECK_EQ(f.widths.wanted(Side::Sidebar), 320.0);
    f.view.columns.sidebar.shown = true;
    f.view.columns.sidebar.width = 320;
    f.controls.attach(shown);
    f.built = shown;
    f.executor.runAll();
    f.take();
    f.apply(planWith(Column::None));
    CHECK_EQ(f.take(), "-sidebar min-sidebar200 sidebar210 [controls: sidebar back to 210] layout");
}

TEST(aRebuiltSideGetsANewFooter) {
    Fixture f;
    f.start(Column::Sidebar);
    ShellPlan target = planWith(Column::Sidebar);
    target.sidebar = Region{"playlist-picker"};
    f.controls.leave(target, diff(f.built, target));
    CHECK_EQ(f.take(), "-sidebar");  // before the side goes; the minimum stays
    f.controls.sideRemoved(Side::Sidebar);
    f.view.columns.sidebar.minimum = 200;  // a new item
    f.controls.applyMinimums(target);
    f.controls.attach(target);
    CHECK_EQ(f.take(), "min-sidebar320 +sidebar(playback_controls)");
    // A side that goes with its footer on takes it along.
    f.built = target;
    f.controls.sideRemoved(Side::Inspector);
    CHECK(f.controls.footer() == Column::Sidebar);
    f.controls.sideRemoved(Side::Sidebar);
    CHECK(f.controls.footer() == Column::None);
}

TEST(whatStaysIsLeftAlone) {
    Fixture f;
    f.start(Column::Middle);
    ShellPlan target = planWith(Column::Middle);
    target.inspectorShown = false;
    f.apply(target);
    CHECK_EQ(f.take(), "layout");
    f.controls.attach(target);
    CHECK_EQ(f.take(), "");
}

TEST(noFooterWithoutAColumnOrControls) {
    Fixture f;
    f.view.columns.sidebar.there = false;
    f.start(Column::Sidebar);
    CHECK(f.controls.footer() == Column::None);
    f.controls.leave(planWith(Column::None), Controls);
    CHECK_EQ(f.take(), "");
    ShellPlan none = planWith(Column::Middle);
    none.controls.reset();
    f.controls.attach(none);
    ShellPlan tabs = planWith(Column::Middle);
    tabs.tabs = true;
    f.controls.attach(tabs);
    f.view.columns.inspector.minimum = 1;
    f.controls.applyMinimums(tabs);
    CHECK_EQ(f.take(), "");
}

TEST(nothingRunsOnceTheShellIsGone) {
    View view;
    ShellConfig config{makeMemorySettings()};
    ManualExecutor executor;
    ShellPlan built = planWith(Column::Sidebar);
    {
        SideWidthState widths{view, config, view, executor, false};
        ControlsColumn controls{view, widths, built, view, executor};
        widths.windowReady();
        controls.start();
        controls.resized();
        view.columns.take();
    }
    executor.runAll();
    CHECK_EQ(view.columns.take(), "");
}
