//
//  ShellLogText.h
//  foo_jl_shell
//
//  The log lines about a plan: at the start and after each apply.
//

#pragma once

#include "shell/ShellLayoutParams.h"
#include "shell/ShellLook.h"
#include "shell/ShellPlan.h"

JL_COMPONENT_BEGIN(shell)

/// "a,b", "none" for no names.
std::string listText(const std::vector<std::string>& names);
std::string regionsText(const std::vector<Region>& regions);
std::vector<std::string> elementsOf(const std::vector<Region>& regions);

/// Where the controls are: "playback_controls (bar)", "(top)", "(sidebar
/// footer)", or under Waveform on top with a side chosen that has no column
/// now "(bar; sidebar hidden)", "(bar; no sidebar)"; "none" without them.
std::string controlsText(const ShellPlan& plan, Preset preset, ControlsPlace place);

/// "glass", "glass (no Liquid Glass)", "solid" or "solid (reduce
/// transparency)", then what else is set: ", clear", ", frosted (increase
/// contrast)", ", large corners".
std::string lookText(const ShellPlan& plan, const EffectiveLook& look);

/// The stored mode, and the plan's if that one isn't installed.
std::string paneModeText(PaneMode stored, PaneMode built);
/// `open`: nothing without a pane.
std::string paneStateText(std::optional<bool> open);

/// What the lines name beside the plan.
struct ShellState {
    Preset preset = Preset::LayoutLine;
    ControlsPlace controlsPlace = ControlsPlace::Bar;
    PaneMode paneMode = PaneMode::Vis;
    EffectiveLook look;
};

std::string startText(std::string_view version, const ShellPlan& plan, const ShellState& state);
/// Settings on the layout line that nothing reads, a line each.
std::vector<std::string> ignoredLayoutTexts(const LayoutParams& layout, Preset preset);
/// `pairs`: "key=value", as foobar2000 passed them.
std::string layoutParametersText(const std::vector<std::string>& pairs);
std::string leftOutText(const std::vector<std::string>& names);

std::string applyText(unsigned changes, const ShellPlan& plan, const ShellState& state, std::optional<bool> paneOpen);
/// Tabs mode; nothing for a change to a setting that it doesn't read.
std::optional<std::string> tabsApplyText(unsigned changes, const ShellPlan& plan);

std::string accessibilityText(const ShellPlan& plan, const EffectiveLook& look);

JL_COMPONENT_END
