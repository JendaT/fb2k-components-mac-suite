//
//  ApplyStepsTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/ApplySteps.h"

#include <algorithm>

using namespace jl::shell;
using Kind = ApplyStep::Kind;

namespace {

ShellPlan planWith(Column column) {
    ShellPlan plan;
    plan.sidebar = Region{"plorg"};
    plan.inspector = {Region{"biography"}};
    plan.sidebarShown = plan.inspectorShown = true;
    plan.pages = {Region{"simplaylist"}};
    plan.controls = Region{"playback_controls"};
    plan.seekbar = Region{"wave"};
    plan.seekbarEdge = Edge::Bottom;
    plan.controlsColumn = column;
    plan.controlsEdge = column == Column::None ? Edge::Bottom : Edge::None;
    return plan;
}

std::string text(const ApplyStep& step) {
    const std::string side = columnName(columnOf(step.side));
    switch (step.kind) {
        case Kind::Titlebar: return "titlebar";
        case Kind::Look: return "look";
        case Kind::ControlsLeave: return "leave";
        case Kind::ShowSide: return "show-" + side;
        case Kind::ReplaceSide: return "replace-" + side;
        case Kind::DrawerTabs: return "tabs-" + side;
        case Kind::Pages: return "pages";
        case Kind::ControlsMinimums: return "minimums";
        case Kind::FitFold: return std::string("fit-") + columnName(step.column) + (step.footer ? "+footer" : "");
        case Kind::Bands: return "bands";
        case Kind::ControlsCome: return "come";
        case Kind::Pane: return "pane";
    }
    return "?";
}

std::string steps(const ShellPlan& built, const ShellPlan& target) {
    std::string all;
    for (const ApplyStep& step : applySteps(built, target, diff(built, target))) all += (all.empty() ? "" : " ") + text(step);
    return all;
}

}  // namespace

TEST(nothingChanged) {
    CHECK_EQ(steps(planWith(Column::None), planWith(Column::None)), "");
}

TEST(oneThingAtATime) {
    const ShellPlan built = planWith(Column::None);
    const auto change = [&](auto edit) {
        ShellPlan target = built;
        edit(target);
        return steps(built, target);
    };
    CHECK_EQ(change([](ShellPlan& p) { p.titlebar = Titlebar::Compact; }), "titlebar");
    CHECK_EQ(change([](ShellPlan& p) { p.corners = Corners::Large; }), "look");
    CHECK_EQ(change([](ShellPlan& p) { p.sidebarShown = false; }), "leave show-sidebar minimums");
    CHECK_EQ(change([](ShellPlan& p) { p.inspectorShown = false; }), "leave show-inspector minimums");
    CHECK_EQ(change([](ShellPlan& p) { p.sidebar = Region{"albumlist"}; }), "leave replace-sidebar minimums");
    CHECK_EQ(change([](ShellPlan& p) { p.inspector.clear(); }), "leave replace-inspector minimums");
    // Replaced, it comes shown or hidden already.
    CHECK_EQ(change([](ShellPlan& p) {
                 p.sidebar.reset();
                 p.sidebarShown = false;
             }),
             "leave replace-sidebar minimums");
    CHECK_EQ(change([](ShellPlan& p) { p.sidebarDrawer = {"queue_manager"}; }), "tabs-sidebar");
    CHECK_EQ(change([](ShellPlan& p) { p.inspectorDrawer = {"queue_manager"}; }), "tabs-inspector");
    CHECK_EQ(change([](ShellPlan& p) { p.pages.clear(); }), "pages");
    CHECK_EQ(change([](ShellPlan& p) { p.pane = {"spectrum"}; }), "pane");
    CHECK_EQ(change([](ShellPlan& p) { p.seekbarEdge = Edge::Top; }),
             "leave minimums fit-sidebar fit-middle fit-inspector bands come");
}

TEST(theControlsMove) {
    // The column about to get the footer is fitted when it comes.
    CHECK_EQ(steps(planWith(Column::None), planWith(Column::Sidebar)), "leave minimums fit-middle fit-inspector bands come");
    CHECK_EQ(steps(planWith(Column::None), planWith(Column::Middle)), "leave minimums fit-sidebar fit-inspector bands come");
    CHECK_EQ(steps(planWith(Column::None), planWith(Column::Inspector)), "leave minimums fit-sidebar fit-middle bands come");
    CHECK_EQ(steps(planWith(Column::Sidebar), planWith(Column::Inspector)), "leave minimums fit-sidebar fit-middle come");
    CHECK_EQ(steps(planWith(Column::Middle), planWith(Column::None)), "leave minimums fit-sidebar fit-middle fit-inspector bands come");
}

TEST(aFooterThatStays) {
    const ShellPlan built = planWith(Column::Sidebar);
    ShellPlan target = built;
    target.seekbarEdge = Edge::Top;
    CHECK_EQ(steps(built, target), "leave minimums fit-sidebar+footer fit-middle fit-inspector bands come");
    // Its side is replaced and nothing else: a new one all the same.
    target = built;
    target.sidebar = Region{"albumlist"};
    CHECK_EQ(steps(built, target), "leave replace-sidebar minimums come");
    target = built;
    target.inspectorShown = false;
    CHECK_EQ(steps(built, target), "leave show-inspector minimums");
}

TEST(everythingAtOnce) {
    const ShellPlan built = planWith(Column::Sidebar);
    ShellPlan target = planWith(Column::Inspector);
    target.titlebar = Titlebar::Compact;
    target.corners = Corners::Large;
    target.sidebarShown = false;
    target.inspector = {Region{"albumart_ext"}};
    target.sidebarDrawer = target.inspectorDrawer = target.pane = {"queue_manager"};
    target.pages.clear();
    target.seekbar.reset();
    CHECK_EQ(steps(built, target), "titlebar look leave show-sidebar replace-inspector tabs-sidebar tabs-inspector pages minimums "
                                   "fit-sidebar fit-middle bands come pane");
}

TEST(tabsModeHasOnlyItsPages) {
    ShellPlan built = planWith(Column::None);
    built.tabs = true;
    ShellPlan target = planWith(Column::Sidebar);
    target.tabs = true;
    CHECK_EQ(steps(built, target), "");
    target.pages.clear();
    CHECK_EQ(steps(built, target), "pages");
}

TEST(theOrderHoldsForEveryChange) {
    for (const Column from : {Column::None, Column::Sidebar, Column::Middle, Column::Inspector}) {
        for (const Column to : {Column::None, Column::Sidebar, Column::Middle, Column::Inspector}) {
            const ShellPlan built = planWith(from), target = planWith(to);
            for (unsigned changes = 0; changes < 2 * InspectorDrawer; ++changes) {
                // Kind lists them in order; showing and replacing are one place.
                const auto place = [](const ApplyStep& s) { return s.kind == Kind::ReplaceSide ? Kind::ShowSide : s.kind; };
                const std::vector<ApplyStep> all = applySteps(built, target, changes);
                const bool inOrder = std::is_sorted(all.begin(), all.end(), [&](const ApplyStep& a, const ApplyStep& b) { return place(a) < place(b); });
                const bool leaves = std::any_of(all.begin(), all.end(), [](const ApplyStep& s) { return s.kind == Kind::ControlsLeave; });
                const bool comes = std::any_of(all.begin(), all.end(), [](const ApplyStep& s) { return s.kind == Kind::ControlsCome; });
                if (!inOrder || (from == to && comes && !leaves)) CHECK_EQ(changes, ~0u);
            }
        }
    }
}

TEST(howASideComesOrGoes) {
    // there, loaded, shown now, shown
    for (const bool loaded : {false, true}) {
        for (const bool shown : {false, true}) {
            CHECK(sideShowing(false, loaded, !shown, shown) == SideShowing::Same);
            CHECK(sideShowing(true, loaded, shown, shown) == SideShowing::Same);
        }
        CHECK(sideShowing(true, loaded, true, false) == SideShowing::Hide);
    }
    CHECK(sideShowing(true, false, false, true) == SideShowing::First);
    CHECK(sideShowing(true, true, false, true) == SideShowing::Show);
}
