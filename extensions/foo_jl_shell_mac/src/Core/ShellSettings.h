//
//  ShellSettings.h
//  foo_jl_shell
//
//  The shell's Preferences as plain values, and how stored values read back.
//  SDK-free: Integration/ShellConfig loads the configStore into a map and
//  calls parseSettings; Tests/ShellSettingsTests.cpp covers the rules.
//

#pragma once

#include <map>
#include <string>
#include <vector>

namespace jlshell {

enum class Preset { BarBottom, WaveTop, LayoutLine };
enum class Look { Glass, Solid };

/// Stored setting names, without the "foo_jl_shell." prefix ShellConfig adds.
namespace keys {
inline constexpr const char* kLayoutPreset = "layout_preset";   // string: bar_bottom, wave_top, layout_line
inline constexpr const char* kShowSidebar = "show_sidebar";     // int 0/1
inline constexpr const char* kShowInspector = "show_inspector"; // int 0/1
inline constexpr const char* kFullBleed = "full_bleed";         // int 0/1
inline constexpr const char* kAppearance = "appearance";        // string: glass, solid
inline constexpr const char* kVisElements = "vis_elements";     // string: comma list, or "none"
// State the shell writes itself, with no notification (not in settingKeys).
inline constexpr const char* kSidebarWidth = "sidebar_width";     // int pt, 0 = initial width
inline constexpr const char* kInspectorWidth = "inspector_width"; // int pt, 0 = initial width
inline constexpr const char* kPaneOpen = "pane_open";             // int 0/1: the visualisation pane is open
inline constexpr const char* kPaneHeight = "pane_height";         // int pt, 0 = half the column
}

struct SettingKey {
    const char* name;
    bool isInt;  // stored with setConfigInt (bools as 0/1); otherwise a string
};

/// Every settings key. State the shell writes itself (widths, pane state)
/// is not a setting and is not listed.
const std::vector<SettingKey>& settingKeys();

/// How a visualisation shares the pane's width (P11-10).
enum class PaneKind { Flexible, Square };

struct VisCandidate {
    const char* element;  // layout name
    const char* title;    // Preferences label
    PaneKind kind;
};

/// The visualisations the pane may host, in pane order.
const std::vector<VisCandidate>& visCandidates();

/// How `element` shares the pane's width: its candidate's kind; Flexible
/// for a name that isn't a candidate.
PaneKind paneKindOf(const std::string& element);

struct ShellSettings {
    Preset preset = Preset::BarBottom;
    Look look = Look::Glass;
    bool sidebar = true, inspector = true, fullBleed = true;
    std::vector<std::string> vis{"spectrum", "vectorscope"};  // candidate order, no duplicates
};

/// `stored` maps a key name to its stored value as text (ints as decimal);
/// an absent key is not in the map. Absent or unknown values read as the
/// default. vis_elements: "none" means empty; otherwise the names that are
/// candidates, in candidate order; a list with no candidate reads as the
/// default.
ShellSettings parseSettings(const std::map<std::string, std::string>& stored);

const char* presetToStored(Preset preset);
const char* lookToStored(Look look);
/// "none" when empty, otherwise the names joined with commas.
std::string visToStored(const std::vector<std::string>& vis);

/// ASCII whitespace (space, tab) trimmed from both ends.
std::string trimmed(const std::string& text);
/// ASCII case-insensitive comparison.
bool equalsIgnoringCase(const std::string& text, const char* other);

}  // namespace jlshell
