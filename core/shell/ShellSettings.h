//
//  ShellSettings.h
//  foo_jl_shell
//
//  The shell's Preferences as plain values, and how stored values read back.
//  ShellConfig loads the store into a map and calls parseSettings;
//  tests/ShellSettingsTests.cpp covers the rules.
//

#pragma once

#include "common/Base.h"

#include <array>
#include <map>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

enum class Preset { BarBottom, WaveTop, LayoutLine };
enum class Look { Glass, Solid };
/// What the visualisation pane shows (P12-5): Spectrum and Vectorscope;
/// Spectrogram in their place; or Spectrogram over the pages, with Spectrum
/// and Vectorscope in the pane below.
enum class PaneMode { Vis, Spectrogram, SpectrogramOverPages };
/// The look variants (P12-6, D374): the panels' and bands' corner radius,
/// and how see-through Glass is. Solid ignores the glass style.
enum class Corners { Standard, Large };
enum class GlassStyle { Frosted, Clear };
/// Where Playback Controls sits under "Waveform on top" (P13b, D400-D401):
/// the full-width bar along the bottom, or a footer at the bottom of the
/// sidebar, the middle column or the inspector. The other presets ignore it.
enum class ControlsPlace { Bar, Sidebar, Middle, Inspector };
/// The host window's titlebar (P13c, D402-D404): Standard (foobar2000's
/// title bar and toolbar, the panels below them); FullBleed (the background
/// runs under a transparent titlebar, the title hidden); Compact (FullBleed
/// with foobar2000's toolbar hidden, the panels reaching the window top).
enum class Titlebar { Standard, FullBleed, Compact };

/// Stored setting names, without the "foo_jl_shell." prefix ShellConfig adds.
namespace keys {
inline constexpr const char* kLayoutPreset = "layout_preset";   // string: bar_bottom, wave_top, layout_line
inline constexpr const char* kShowSidebar = "show_sidebar";     // int 0/1
inline constexpr const char* kShowInspector = "show_inspector"; // int 0/1
inline constexpr const char* kFullBleed = "full_bleed";         // int 0/1: read only when titlebar is absent or unknown
inline constexpr const char* kTitlebar = "titlebar";            // string: standard, full_bleed, compact
inline constexpr const char* kAppearance = "appearance";        // string: glass, solid
inline constexpr const char* kVisElements = "vis_elements";     // string: comma list, or "none"
inline constexpr const char* kSidebarDrawer = "sidebar_drawer";     // string: drawer candidates in tab order, or "none"
inline constexpr const char* kInspectorDrawer = "inspector_drawer"; // string: the same
inline constexpr const char* kPaneMode = "pane_mode";               // string: vis, spectrogram, spectrogram_over_pages
inline constexpr const char* kCornerRadius = "corner_radius";       // string: standard, large
inline constexpr const char* kGlass = "glass";                      // string: frosted, clear
inline constexpr const char* kSidebarElement = "sidebar_element";   // string: plorg, playlist-picker
inline constexpr const char* kPlaylistElement = "playlist_element"; // string: simplaylist, playlist, jl_search
inline constexpr const char* kControlsPlace = "controls_place";     // string: bar, sidebar, middle, inspector
inline constexpr const char* kControlsWidth = "controls_width";     // int pt
// State the shell writes itself, with no notification (not in settingKeys).
inline constexpr const char* kSidebarWidth = "sidebar_width";     // int pt, 0 = initial width
inline constexpr const char* kInspectorWidth = "inspector_width"; // int pt, 0 = initial width
inline constexpr const char* kPaneOpen = "pane_open";             // int 0/1: the visualisation pane is open
inline constexpr const char* kPaneOpenPages = "pane_open_pages"; // string: each content page's own fold (core/shell/ShellPages.h)
inline constexpr const char* kPaneHeight = "pane_height";         // int pt, 0 = half the column
inline constexpr const char* kSidebarDrawerOpen = "sidebar_drawer_open";         // int 0/1
inline constexpr const char* kSidebarDrawerHeight = "sidebar_drawer_height";     // int pt, 0 = half the column
inline constexpr const char* kSidebarDrawerTab = "sidebar_drawer_tab";           // string: element name, "" = first tab
inline constexpr const char* kInspectorDrawerOpen = "inspector_drawer_open";     // int 0/1
inline constexpr const char* kInspectorDrawerHeight = "inspector_drawer_height"; // int pt, 0 = half the column
inline constexpr const char* kInspectorDrawerTab = "inspector_drawer_tab";       // string: element name, "" = first tab
}

struct SettingKey {
    const char* name;
    bool isInt;  // stored with setConfigInt (bools as 0/1); otherwise a string
};

/// Every settings key. State the shell writes itself (widths, pane state)
/// is not a setting and is not listed. pane_mode is a setting the shell's
/// menus write (not the Preferences page).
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
/// for a name that isn't a candidate (Spectrogram, which takes the full
/// pane width).
PaneKind paneKindOf(const std::string& element);

/// What a side's bottom drawer may show (P12), in Preferences menu order.
struct DrawerCandidate {
    const char* element;  // layout name
    const char* title;    // tab title
};

const std::vector<DrawerCandidate>& drawerCandidates();

/// The candidate's tab title, or "" for a name that isn't a candidate.
const char* drawerTitle(const std::string& element);

/// Most tabs a stored drawer list keeps (the layout line has no cap).
inline constexpr size_t kDrawerTabsMax = 3;

/// The stored lists' defaults.
const std::vector<std::string>& defaultSidebarDrawer();
const std::vector<std::string>& defaultInspectorDrawer();

/// One drawer's row of tab pop-ups in Preferences (P12-4): position i holds
/// a candidate's element name, or "" for None.
using DrawerRow = std::array<std::string, kDrawerTabsMax>;

/// A stored list as Preferences shows it: its names from the left, None
/// after them (at most kDrawerTabsMax names).
DrawerRow drawerRowFromList(const std::vector<std::string>& list);

/// The list Preferences stores after the pop-up at `position` of `row` (the
/// row as last loaded) picks `choice` ("" for None). A candidate already at
/// another position takes the changed position's previous value: a swap,
/// which is how the tab order changes. The row is then read from left to
/// right, skipping None. A position past the row changes nothing.
std::vector<std::string> drawerListAfterChoice(const DrawerRow& row, size_t position, const std::string& choice);

/// SimPlaylist's search element (SimPlaylist 2.1), whose page is titled
/// Browser: the Playlist page choice "SimPlaylist with Browser" stores it and
/// adds its page after the Playlist page.
inline constexpr const char* kSearchPageElement = "jl_search";

/// An element Preferences can put in a region (P12-9, D388).
struct ElementChoice {
    const char* element;  // layout name, also the stored value
    const char* title;    // Preferences pop-up title
};

/// The sidebar's element, in Preferences menu order, the default first:
/// Playlist Organizer, then foobar2000's playlist list.
const std::vector<ElementChoice>& sidebarElementChoices();
/// The Playlist page's element, in Preferences menu order, the default
/// first: SimPlaylist, then foobar2000's playlist view, then "SimPlaylist
/// with Browser" (stored as jl_search): SimPlaylist stays the Playlist page
/// and SimPlaylist 2.1's search element gets a page after it, the Browser page.
const std::vector<ElementChoice>& playlistElementChoices();

/// The room of the controls beside the seekbar, in points.
inline constexpr double kControlsWidth = 320, kControlsWidthMost = 640;

struct ShellSettings {
    Preset preset = Preset::BarBottom;
    Look look = Look::Solid;  // Refined by default. Preserve both stored names.
    bool sidebar = true, inspector = true;
    Titlebar titlebar = Titlebar::FullBleed;
    std::vector<std::string> vis{"spectrum", "vectorscope"};  // candidate order, no duplicates
    /// Drawer candidates in tab order: no duplicates, at most kDrawerTabsMax.
    std::vector<std::string> sidebarDrawer = defaultSidebarDrawer();
    std::vector<std::string> inspectorDrawer = defaultInspectorDrawer();
    PaneMode paneMode = PaneMode::Vis;
    Corners corners = Corners::Standard;
    GlassStyle glass = GlassStyle::Frosted;
    /// One of sidebarElementChoices() / playlistElementChoices() (P12-9).
    std::string sidebarElement = sidebarElementChoices().front().element;
    std::string playlistElement = playlistElementChoices().front().element;
    /// Counts only under Preset::WaveTop (core/shell/ShellPlan.h).
    ControlsPlace controlsPlace = ControlsPlace::Bar;
    /// Counts only where the controls and the seekbar share a band.
    double controlsWidth = kControlsWidth;
};

/// `stored` maps a key name to its stored value as text (ints as decimal);
/// an absent key is not in the map. Absent or unknown values read as the
/// default; enum values are trimmed and compared exactly. vis_elements:
/// "none" (any case) means empty; otherwise the names that are candidates,
/// in candidate order; a list with no candidate reads as the default.
/// sidebar_drawer and inspector_drawer: "none" (any case) means empty;
/// otherwise the names that exactly match a drawer candidate, in the stored
/// order, without duplicates, at most kDrawerTabsMax; a list with no
/// candidate reads as the default. sidebar_element and playlist_element are
/// enum values too, each one of its choices' elements; so is controls_place.
/// controls_width: a whole number, brought within its range.
/// titlebar: a valid value wins; otherwise the legacy full_bleed decides,
/// "0" Standard, "1" FullBleed, absent or anything else FullBleed.
ShellSettings parseSettings(const std::map<std::string, std::string>& stored);

const char* presetToStored(Preset preset);
const char* lookToStored(Look look);
const char* paneModeToStored(PaneMode mode);
const char* cornersToStored(Corners corners);
const char* glassStyleToStored(GlassStyle glass);
const char* controlsPlaceToStored(ControlsPlace place);
const char* titlebarToStored(Titlebar titlebar);
/// The legacy full_bleed value Preferences writes beside titlebar, so an
/// older build reads something close: 0 for Standard, 1 otherwise.
bool fullBleedFlagFor(Titlebar titlebar);
/// "none" when empty, otherwise the names joined with commas (also the
/// drawer lists' stored form).
std::string visToStored(const std::vector<std::string>& vis);

/// Titles joined for a sentence: "A", "A and B", "A, B and C"; "" for none.
std::string joinedTitles(const std::vector<std::string>& titles);

/// ASCII whitespace (space, tab) trimmed from both ends.
std::string trimmed(const std::string& text);
/// ASCII case-insensitive comparison.
bool equalsIgnoringCase(const std::string& text, const char* other);

JL_COMPONENT_END
