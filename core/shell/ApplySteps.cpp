//
//  ApplySteps.cpp
//  foo_jl_shell
//

#include "shell/ApplySteps.h"

JL_COMPONENT_BEGIN(shell)

std::vector<ApplyStep> applySteps(const ShellPlan& built, const ShellPlan& target, unsigned changes) {
    using Kind = ApplyStep::Kind;
    std::vector<ApplyStep> steps;
    const auto changed = [&](unsigned what) { return (changes & what) != 0; };
    if (built.tabs) {
        if (changed(Pages)) steps.push_back({Kind::Pages});
        return steps;
    }

    if (changed(Chrome)) steps.push_back({Kind::Titlebar});
    if (changed(Restyle)) steps.push_back({Kind::Look});
    const bool controls = changed(Controls | Band | SidebarShown | SidebarElement | InspectorShown | InspectorElement);
    if (controls) steps.push_back({Kind::ControlsLeave});
    const auto side = [&](Side which, unsigned shown, unsigned element) {
        if (changed(element)) {
            steps.push_back({Kind::ReplaceSide, which});
        } else if (changed(shown)) {
            steps.push_back({Kind::ShowSide, which});
        }
    };
    side(Side::Sidebar, SidebarShown, SidebarElement);
    side(Side::Inspector, InspectorShown, InspectorElement);
    if (changed(SidebarDrawer)) steps.push_back({Kind::DrawerTabs, Side::Sidebar});
    if (changed(InspectorDrawer)) steps.push_back({Kind::DrawerTabs, Side::Inspector});
    if (changed(Pages)) steps.push_back({Kind::Pages});
    if (controls) steps.push_back({Kind::ControlsMinimums});

    const bool stays = footerKept(built, target, changes);
    if (changed(Band | Controls)) {
        for (const Column column : {Column::Sidebar, Column::Middle, Column::Inspector}) {
            const bool footer = column == target.controlsColumn;
            // The one about to get the footer is fitted when it does.
            if (footer && !stays) continue;
            steps.push_back({.kind = Kind::FitFold, .column = column, .footer = footer});
        }
        if (changed(Band)) steps.push_back({Kind::Bands});
        steps.push_back({Kind::ControlsCome});
    } else if (!stays) {
        // The side holding the footer was replaced.
        steps.push_back({Kind::ControlsCome});
    }
    if (changed(Pane)) steps.push_back({Kind::Pane});
    return steps;
}

SideShowing sideShowing(bool there, bool loaded, bool shownNow, bool shown) {
    if (!there || shown == shownNow) return SideShowing::Same;
    if (!shown) return SideShowing::Hide;
    return loaded ? SideShowing::Show : SideShowing::First;
}

JL_COMPONENT_END
