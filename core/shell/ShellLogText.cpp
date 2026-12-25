//
//  ShellLogText.cpp
//  foo_jl_shell
//

#include "shell/ShellLogText.h"

JL_COMPONENT_BEGIN(shell)

namespace {

std::string joined(const std::vector<std::string>& parts, std::string_view separator) {
    if (parts.empty()) return "none";
    std::string out = parts.front();
    for (std::size_t i = 1; i < parts.size(); ++i) out.append(separator).append(parts[i]);
    return out;
}

}  // namespace

std::string listText(const std::vector<std::string>& names) {
    return joined(names, ",");
}

std::vector<std::string> elementsOf(const std::vector<Region>& regions) {
    std::vector<std::string> names;
    for (const Region& region : regions) names.push_back(region.element);
    return names;
}

std::string regionsText(const std::vector<Region>& regions) {
    return listText(elementsOf(regions));
}

std::string controlsText(const ShellPlan& plan, Preset preset, ControlsPlace place) {
    if (!plan.controls) return "none";
    const std::string& name = plan.controls->element;
    if (plan.controlsColumn != Column::None) return name + " (" + columnName(plan.controlsColumn) + " footer)";
    if (plan.controlsEdge == Edge::Top) return name + " (top)";
    const bool inspector = place == ControlsPlace::Inspector;
    if (!plan.tabs && preset == Preset::WaveTop && (inspector || place == ControlsPlace::Sidebar)) {
        const bool there = inspector ? !plan.inspector.empty() : plan.sidebar.has_value();
        const std::string side = inspector ? "inspector" : "sidebar";
        return name + (there ? " (bar; " + side + " hidden)" : " (bar; no " + side + ")");
    }
    return name + " (bar)";
}

std::string lookText(const ShellPlan& plan, const EffectiveLook& look) {
    std::string text;
    if (look.look == Look::Solid) {
        text = plan.look == Look::Glass ? "solid (reduce transparency)" : "solid";
    } else {
        text = look.liquidGlass ? "glass" : "glass (no Liquid Glass)";
        if (look.clear) {
            text += ", clear";
        } else if (plan.glass == GlassStyle::Clear) {
            text += ", frosted (increase contrast)";
        }
    }
    if (plan.corners == Corners::Large) text += ", large corners";
    return text;
}

std::string paneModeText(PaneMode stored, PaneMode built) {
    const std::string text = paneModeToStored(stored);
    return stored == built ? text : text + " (not installed: " + paneModeToStored(built) + ")";
}

std::string paneStateText(std::optional<bool> open) {
    return !open ? "none" : *open ? "open" : "closed";
}

std::string startText(std::string_view version, const ShellPlan& plan, const ShellState& state) {
    const std::string mode = plan.tabs ? std::string("tabs mode")
                                       : std::string("window mode, preset=") + presetToStored(state.preset) + ", look=" + lookText(plan, state.look);
    const std::string sidebar = plan.sidebar ? plan.sidebar->element + (plan.sidebarShown ? "" : " (hidden)") : "none";
    const std::string inspector = regionsText(plan.inspector) + (!plan.inspector.empty() && !plan.inspectorShown ? " (hidden)" : "");
    const std::string seekbar = plan.seekbar ? plan.seekbar->element + (plan.seekbarEdge == Edge::Top ? " (top)" : "") : "none";
    return std::string(version) + " starting (" + mode + "): sidebar=" + sidebar + " pages=" + regionsText(plan.pages) +
           " inspector=" + inspector + " controls=" + controlsText(plan, state.preset, state.controlsPlace) + " seekbar=" + seekbar +
           " pane=" + listText(plan.pane) + " pane mode=" + paneModeText(state.paneMode, plan.paneMode) +
           " drawers sidebar=" + listText(plan.sidebarDrawer) + " inspector=" + listText(plan.inspectorDrawer) +
           " titlebar=" + titlebarToStored(plan.titlebar) + " meter=" + (plan.meter ? "on" : "off");
}

std::vector<std::string> ignoredLayoutTexts(const LayoutParams& layout, Preset preset) {
    std::vector<std::string> lines;
    if (layout.tabs) return lines;
    if (layout.chromeGiven) lines.push_back("chrome= is ignored; the titlebar is in Preferences");
    if (preset != Preset::LayoutLine && hasRegionKeys(layout)) {
        lines.push_back("layout line region settings ignored: preset is not From the layout line");
    }
    return lines;
}

std::string layoutParametersText(const std::vector<std::string>& pairs) {
    return "layout parameters received: " + joined(pairs, " ");
}

std::string leftOutText(const std::vector<std::string>& names) {
    return "left out (not installed, or shown elsewhere): " + joined(names, ", ");
}

std::string applyText(unsigned changes, const ShellPlan& plan, const ShellState& state, std::optional<bool> paneOpen) {
    return "apply: " + describeChanges(changes) + " (preset=" + presetToStored(state.preset) + " look=" + lookText(plan, state.look) +
           " titlebar=" + titlebarToStored(plan.titlebar) + " controls=" + controlsText(plan, state.preset, state.controlsPlace) +
           " pane mode=" + paneModeText(state.paneMode, plan.paneMode) + " pane=" + paneStateText(paneOpen) + ")";
}

std::optional<std::string> tabsApplyText(unsigned changes, const ShellPlan& plan) {
    if (!changes) return std::nullopt;
    return "apply: " + describeChanges(changes) + " (tabs mode, pages=" + regionsText(plan.pages) + ")";
}

std::string accessibilityText(const ShellPlan& plan, const EffectiveLook& look) {
    return "accessibility: look=" + lookText(plan, look);
}

JL_COMPONENT_END
