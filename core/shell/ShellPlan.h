//
//  ShellPlan.h
//  foo_jl_shell
//
//  What a shell shows: settings and layout parameters combined under the
//  precedence rules (D347, D348), and what changed between two plans. SDK-free;
//  Tests/ShellPlanTests.cpp covers the rules.
//
//  Window mode:
//  - the stored preset picks the layout;
//  - under "Player bar at the bottom" and "Waveform on top" the regions are
//    the defaults below, an element that doesn't resolve is left out, and
//    the sidebar and inspector are shown per their checkboxes;
//  - under "From the layout line" a region key in the line counts (none or
//    empty: none; a name that doesn't resolve: placeholder), a key it leaves
//    out gets the default if that resolves, and the checkboxes don't apply;
//  - the inspector is a list of pages (B2): the line's inspector= under
//    "From the layout line", otherwise kDefaultInspector. Each entry follows
//    its source's rule: a default entry that doesn't resolve is left out, so
//    without File Info the default is Biography alone; an entry typed in the
//    line stays, as a placeholder. One instance of each element in the list,
//    compared by `identity` as the drawers are (below): a repeat is left out;
//  - the sidebar's element and the first (Playlist) page's element are the
//    Preferences choices (P12-9, D388) in place of plorg and simplaylist, in
//    every preset; a line's sidebar= or pages= still wins under "From the
//    layout line". The page keeps its built-in title, Playlist;
//  - look, the titlebar and the pane come from Preferences in every preset,
//    and so do the look variants (corner radius, glass style; P12-6).
//  - under "Waveform on top" Playback Controls sits where Preferences put it
//    (P13b, D400-D401): in the bar along the bottom, or in a footer at the
//    bottom of the sidebar, the middle column or the inspector. A side
//    column counts only while shown; a hidden one puts the controls back in
//    the bar. The other presets keep them in the bar.
//  - each side with a region has a bottom drawer (P12): its tabs are the
//    line's sidebar_drawer= / inspector_drawer= under "From the layout
//    line" when given, otherwise the Preferences list; names that don't
//    resolve are left out, and so is a name shown elsewhere (the sidebar's
//    element, an inspector page, a page, or for the inspector a sidebar
//    tab): one instance of each, compared by the element a name
//    instantiates (`identity`), so an alias of a shown element counts as
//    shown. A hidden side keeps its list.
//  - the pane mode (P12-5, the shell's menus) picks what the pane shows:
//    Spectrum and Vectorscope (the enabled ones that resolve); Spectrogram
//    in their place; or Spectrogram over the pages, with Spectrum and
//    Vectorscope in the pane. Without Spectrogram the mode reads as the
//    first, and "spectrogram" is left out.
//  Tabs mode reads the line as 0.2.0 did and, of the Preferences, only the
//  Playlist page's element, which stands in for simplaylist in the default
//  pages (no pages= in the line). Its inspector= is a list too, read as
//  pages= is: a page per name, a placeholder for one that doesn't resolve.
//  It has no drawers and no pane; its look is Standard corners and Frosted
//  glass, and its titlebar Standard.
//

#pragma once

#include "shell/ShellLayoutParams.h"
#include "shell/ShellSettings.h"

#include <functional>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

/// Defaults under the presets (and for keys the layout line leaves out).
/// The sidebar's is the first of sidebarElementChoices(); Preferences may
/// choose another (P12-9).
inline constexpr const char* kDefaultSidebar = "plorg";
/// The inspector's pages (B2), as an inspector= value: Biography, then
/// SimPlaylist's File Info panel. defaultInspector() is the parsed list.
inline constexpr const char* kDefaultInspector = "biography,jl_fileinfo";
inline constexpr const char* kDefaultControls = "playback_controls";
inline constexpr const char* kDefaultSeekbar = "waveform-seekbar";
/// The element the Spectrogram pane modes show.
inline constexpr const char* kSpectrogramElement = "spectrogram";
/// Window-mode pages; titles are the built-in labels. The first is the
/// Playlist page, whose element Preferences may choose (P12-9); "SimPlaylist
/// with Browser" keeps SimPlaylist there and adds a Browser page after it.
const std::vector<std::string>& defaultPages();
/// Tabs mode's pages default, as in 0.2.0; the first is the Playlist page too.
const std::vector<std::string>& defaultTabsPages();
/// kDefaultInspector as a list, in page order.
const std::vector<std::string>& defaultInspector();

enum class Edge { None, Bottom, Top };

/// A window-mode column: the sidebar, the middle (content) column or the
/// inspector; None for no column.
enum class Column { None, Sidebar, Middle, Inspector };

struct Region {
    std::string element;
    bool placeholder = false;  // typed in the line but doesn't resolve: the slot shows why
    bool operator==(const Region&) const = default;
};

struct ShellPlan {
    bool tabs = false, meter = false;
    std::optional<Region> sidebar;
    std::vector<Region> inspector;  // its pages in order (B2); empty: no inspector
    bool sidebarShown = false, inspectorShown = false;
    std::vector<Region> pages;
    std::vector<std::string> titles;  // empty titles: built-in labels
    std::optional<Region> controls, seekbar;
    /// seekbarEdge is None exactly when the seekbar is absent. The controls
    /// are present exactly when one of controlsEdge and controlsColumn is
    /// set (never both): controlsColumn is the column whose footer holds
    /// them (Waveform on top only), controlsEdge the band otherwise.
    Edge controlsEdge = Edge::None, seekbarEdge = Edge::None;
    Column controlsColumn = Column::None;
    std::vector<std::string> pane;  // what the pane shows in paneMode; empty: no pane item
    PaneMode paneMode = PaneMode::Vis;  // effective: Vis when Spectrogram doesn't resolve
    std::vector<std::string> paneVis;   // Spectrum and Vectorscope: enabled, resolving, candidate order
    std::string overlay;                // shown over the pages while the pane is open; "" for none
    /// Pane elements whose panels a mode switch keeps, hidden, when it takes
    /// them out of the pane: paneVis, and Spectrogram when it resolves. An
    /// empty `pane` removes the pane item, kept panels included.
    std::vector<std::string> paneKeep;
    bool spectrogramAvailable = false;  // Spectrogram resolves
    std::vector<std::string> sidebarDrawer, inspectorDrawer;  // tab order; empty: no drawer
    Look look = Look::Glass;
    Corners corners = Corners::Standard;  // window mode; tabs mode keeps Standard
    GlassStyle glass = GlassStyle::Frosted;  // window mode; tabs mode keeps Frosted
    Titlebar titlebar = Titlebar::Standard;  // window mode; tabs mode keeps Standard
    /// Diagnostics only (not compared by diff): default elements (inspector
    /// entries included), pane candidates and drawer tabs left out because
    /// they don't resolve, an inspector entry repeating one before it, and
    /// drawer tabs left out because they are shown elsewhere.
    std::vector<std::string> leftOut;
};

/// What a layout name instantiates: the same text for every name that
/// answers to one element (a component's aliases), "" for a name nothing
/// answers to. The UI layer passes the element's GUID. Without one (an
/// empty function), and for "", each name is its own element.
using ElementIdentity = std::function<std::string(const std::string&)>;

ShellPlan makePlan(const ShellSettings& settings, const LayoutParams& params,
                   const std::function<bool(const std::string&)>& resolves,
                   const ElementIdentity& identity = {});

/// The jl_slot a band region gets: Top -> "top", Bottom -> "bar", None -> "".
/// A column footer's controls get "bar" too (P13b).
const char* slotFor(Edge e);

/// For log lines: "sidebar", "middle", "inspector"; "" for None.
const char* columnName(Column column);

enum Change : unsigned {
    Chrome = 1,
    Restyle = 2,
    SidebarShown = 4,
    SidebarElement = 8,
    InspectorShown = 16,
    InspectorElement = 32,
    Pages = 64,
    Band = 128,
    Pane = 256,
    SidebarDrawer = 512,
    InspectorDrawer = 1024,
    Controls = 2048,
};

/// The parts of `target` that differ from `built`. Chrome: the titlebar.
/// Restyle: the look, the
/// corners or the glass style. Band: either element or either edge changed.
/// Controls: the column holding the controls changed (an edge change, to or
/// from the bar, sets Band too). Pane: the pane, the overlay, paneKeep or
/// the mode.
unsigned diff(const ShellPlan& built, const ShellPlan& target);

/// Whether a live apply from `built` to `target` (`changes` = their diff)
/// keeps Playback Controls' column footer where it is (P13b): the same
/// column and controls, and that column's side not rebuilt for another
/// element. A footer not kept leaves before the side steps and goes on the
/// target's column after them, also when neither Band nor Controls is set
/// (a sidebar choice in Preferences rebuilds the side holding it).
bool footerKept(const ShellPlan& built, const ShellPlan& target, unsigned changes);

/// Comma-separated change names in apply order, "none" for 0.
std::string describeChanges(unsigned changes);

JL_COMPONENT_END
