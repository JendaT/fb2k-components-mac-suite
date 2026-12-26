//
//  ShellMenus.h
//  foo_jl_shell
//
//  The shell's two context menus: the shell menu (a right-click on its own
//  surfaces) and the visualisation pane's (its toggle's right-click). Tabs
//  mode has neither, since the shell is one element among others there.
//

#pragma once

#include "common/Input.h"
#include "common/Log.h"
#include "shell/ShellConfig.h"
#include "shell/ShellPlan.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

/// The ids of the menus' items.
enum class ShellCommand : int {
    None,  // a separator
    TogglePane,
    PaneVis,
    PaneSpectrogram,
    PaneSpectrogramOverPages,
    ToggleSidebarDrawer,
    ToggleInspectorDrawer,
    Preferences,
    CustomizeControls,
};

inline constexpr std::string_view kShellMenuTitle = "JL Shell";
inline constexpr std::string_view kPaneMenuTitle = "Visualisations";

struct ShellMenuState {
    struct Drawer {
        bool there = false;  // the side is shown and its drawer has tabs
        bool open = false;
        std::string titles;  // joinedTitles of its tabs
    };
    bool hasPane = false, paneOpen = false;
    Drawer sidebar, inspector;
    bool customizeControls = false;  // the player bar's controls can be customized
};

/// Empty for no menu.
std::vector<MenuItem> shellMenu(const ShellPlan& plan, const ShellMenuState& state);
std::vector<MenuItem> paneMenu(const ShellPlan& plan, const ShellMenuState& state);

/// The pane mode an item chooses, nullopt for the other items.
std::optional<PaneMode> paneModeOf(ShellCommand command);

/// Stores a mode chosen in either menu, their only writer (D372). The
/// caller then has its own pane opened and calls postChanged().
void choosePaneMode(ShellConfig& config, Log& log, PaneMode mode);

/// "Show Queue and Album List", also a drawer toggle's tip; "Hide " to fold.
std::string showText(bool show, const std::string& titles);

JL_COMPONENT_END
