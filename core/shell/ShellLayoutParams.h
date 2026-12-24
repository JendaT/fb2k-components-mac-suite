//
//  ShellLayoutParams.h
//  foo_jl_shell
//
//  The jl_shell layout line's parameters as plain values. SDK-free: the
//  controller turns the NSDictionary into a map; Tests/ShellLayoutParamsTests
//  covers the rules.
//
//  Rules (from 0.2.0's JLShellController):
//  - values are trimmed of spaces and tabs;
//  - `none` (any case) means none;
//  - lists split on commas; each item is trimmed and empty or `none` items
//    are dropped; titles keep empty items (an empty title keeps the built-in
//    label);
//  - an empty value means none in window mode. In tabs mode it means "not
//    given", as in 0.2.0, so the 0.2.0 default applies;
//  - sidebar_drawer= and inspector_drawer= (P12) are lists like pages=;
//    empty or `none` means no drawer in window mode; tabs mode ignores them;
//  - inspector= (B2) is a list like pages=: one name is one page, several
//    are pages with a switcher; empty or `none` means no inspector;
//  - mode=tabs (any case) is tabs mode; meter=1 turns the meter on;
//  - chrome= is retired: only whether it was given is kept, for a log line.
//

#pragma once

#include "common/Base.h"

#include <map>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

struct LayoutParams {
    bool tabs = false, meter = false, chromeGiven = false;
    std::optional<std::string> sidebar, controls, seekbar;  // "" = none
    std::optional<std::vector<std::string>> inspector;      // empty = none
    std::optional<std::vector<std::string>> pages, titles;
    std::optional<std::vector<std::string>> sidebarDrawer, inspectorDrawer;  // empty = no drawer
};

LayoutParams parseLayoutParams(const std::map<std::string, std::string>& params);

/// A list as pages= reads it: split on commas, items trimmed, empty and
/// `none` (any case) items dropped. "" and "none" give an empty list.
std::vector<std::string> parseNameList(const std::string& list);

/// True when the line sets any region: sidebar=, pages=, titles=,
/// inspector=, controls=, seekbar=, sidebar_drawer= or inspector_drawer=.
bool hasRegionKeys(const LayoutParams& params);

JL_COMPONENT_END
