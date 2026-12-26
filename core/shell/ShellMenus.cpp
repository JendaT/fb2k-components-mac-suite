//
//  ShellMenus.cpp
//  foo_jl_shell
//

#include "shell/ShellMenus.h"

JL_COMPONENT_BEGIN(shell)

namespace {

MenuItem command(ShellCommand id, std::string title) {
    return {.id = static_cast<int>(id), .title = std::move(title)};
}

/// "Show Visualisations" or "Hide Visualisations", while the pane's toggle is there.
void addPaneToggle(std::vector<MenuItem>& items, const ShellMenuState& state) {
    if (state.hasPane) items.push_back(command(ShellCommand::TogglePane, showText(!state.paneOpen, "Visualisations")));
}

/// The three pane modes, the current one checked; none when neither
/// Spectrum or Vectorscope nor Spectrogram is there. A mode that can't show
/// is disabled with the reason.
void addPaneModes(std::vector<MenuItem>& items, const ShellPlan& plan) {
    if (plan.paneVis.empty() && !plan.spectrogramAvailable) return;
    std::vector<std::string> titles;
    for (const std::string& name : plan.paneVis) {
        for (const VisCandidate& candidate : visCandidates()) {
            if (name == candidate.element) titles.emplace_back(candidate.title);
        }
    }
    const auto add = [&](ShellCommand id, std::string title, bool enabled) {
        MenuItem item = command(id, std::move(title));
        item.enabled = enabled;
        item.checked = paneModeOf(id) == plan.paneMode;
        items.push_back(std::move(item));
    };
    const std::string missing = plan.spectrogramAvailable ? "" : " (not installed)";
    add(ShellCommand::PaneVis, titles.empty() ? "Spectrum and Vectorscope (none available)" : joinedTitles(titles), !titles.empty());
    add(ShellCommand::PaneSpectrogram, "Spectrogram" + missing, plan.spectrogramAvailable);
    add(ShellCommand::PaneSpectrogramOverPages, "Spectrogram over the Playlist" + missing, plan.spectrogramAvailable);
}

void addDrawer(std::vector<MenuItem>& items, ShellCommand id, const ShellMenuState::Drawer& drawer) {
    if (drawer.there) items.push_back(command(id, showText(!drawer.open, drawer.titles)));
}

/// The groups one after another, with a separator only between groups that
/// have items.
std::vector<MenuItem> joined(const std::vector<std::vector<MenuItem>>& groups) {
    std::vector<MenuItem> menu;
    for (const std::vector<MenuItem>& group : groups) {
        if (group.empty()) continue;
        if (!menu.empty()) menu.push_back({.kind = MenuItem::Kind::Separator, .id = static_cast<int>(ShellCommand::None)});
        menu.insert(menu.end(), group.begin(), group.end());
    }
    return menu;
}

}  // namespace

std::string showText(bool show, const std::string& titles) {
    return (show ? "Show " : "Hide ") + titles;
}

std::vector<MenuItem> paneMenu(const ShellPlan& plan, const ShellMenuState& state) {
    if (plan.tabs) return {};
    std::vector<MenuItem> toggle, modes;
    addPaneToggle(toggle, state);
    addPaneModes(modes, plan);
    return joined({toggle, modes});
}

std::vector<MenuItem> shellMenu(const ShellPlan& plan, const ShellMenuState& state) {
    if (plan.tabs) return {};
    std::vector<MenuItem> visualisations, drawers;
    addPaneToggle(visualisations, state);
    addPaneModes(visualisations, plan);
    for (MenuItem& item : visualisations) {
        if (paneModeOf(static_cast<ShellCommand>(item.id))) item.indent = 1;  // below the pane's toggle
    }
    addDrawer(drawers, ShellCommand::ToggleSidebarDrawer, state.sidebar);
    addDrawer(drawers, ShellCommand::ToggleInspectorDrawer, state.inspector);
    std::vector<MenuItem> settings;
    if (state.customizeControls) settings.push_back(command(ShellCommand::CustomizeControls, "Customize Playback Controls\xE2\x80\xA6"));
    settings.push_back(command(ShellCommand::Preferences, "JL Shell Preferences\xE2\x80\xA6"));
    return joined({visualisations, drawers, settings});
}

std::optional<PaneMode> paneModeOf(ShellCommand command) {
    switch (command) {
        case ShellCommand::PaneVis: return PaneMode::Vis;
        case ShellCommand::PaneSpectrogram: return PaneMode::Spectrogram;
        case ShellCommand::PaneSpectrogramOverPages: return PaneMode::SpectrogramOverPages;
        default: return std::nullopt;
    }
}

void choosePaneMode(ShellConfig& config, Log& log, PaneMode mode) {
    log.line(std::string("pane mode chosen: ") + paneModeToStored(mode));
    config.saveString(keys::kPaneMode, paneModeToStored(mode));
}

JL_COMPONENT_END
