//
//  ShellPlan.cpp
//  foo_jl_shell
//

#include "ShellPlan.h"

#include <algorithm>
#include <cstddef>

namespace jlshell {

const std::vector<std::string>& defaultPages() {
    static const std::vector<std::string> pages{"simplaylist", "albumart_ext"};
    return pages;
}

const std::vector<std::string>& defaultTabsPages() {
    static const std::vector<std::string> pages{"simplaylist", "albumart_ext", "spectrum"};
    return pages;
}

namespace {

/// `defaults` with the Playlist page's element chosen in Preferences in place
/// of the first (P12-9); the page keeps its title. "SimPlaylist with Search"
/// (kSearchPageElement) keeps the first and puts the search element after it:
/// the shell opens on its first page, and the search element's Browser
/// doesn't show the active playlist.
std::vector<std::string> withPlaylistElement(std::vector<std::string> defaults, const std::string& playlistElement) {
    if (defaults.empty() || playlistElement.empty()) return defaults;
    if (playlistElement == kSearchPageElement) {
        defaults.insert(defaults.begin() + 1, kSearchPageElement);
    } else {
        defaults.front() = playlistElement;
    }
    return defaults;
}

/// A line's titles= when the pages came from the defaults: with the Search
/// page in them (added by the choice, and resolved where window mode leaves
/// out what doesn't), an empty title at its place, its built-in label, so the
/// line's titles stay with the pages they were written for.
std::vector<std::string> titlesForPages(std::vector<std::string> titles, const std::vector<Region>& pages) {
    for (size_t i = 0; i < pages.size(); ++i) {
        if (pages[i].element != kSearchPageElement) continue;
        if (titles.size() > i) titles.insert(titles.begin() + (std::ptrdiff_t)i, "");
        break;
    }
    return titles;
}

ShellPlan makeTabsPlan(const ShellSettings& settings, const LayoutParams& params,
                       const std::function<bool(const std::string&)>& resolves) {
    ShellPlan plan;
    plan.tabs = true;
    plan.meter = params.meter;

    // 0.2.0: every named element gets a slot; one that doesn't resolve shows a placeholder.
    const auto typed = [&](const std::optional<std::string>& name) -> std::optional<Region> {
        if (!name || name->empty()) return std::nullopt;
        return Region{*name, !resolves(*name)};
    };
    plan.sidebar = typed(params.sidebar);
    plan.inspector = typed(params.inspector);
    plan.sidebarShown = plan.sidebar.has_value();
    plan.inspectorShown = plan.inspector.has_value();

    // Of the Preferences, only the Playlist page's element (P12-9), and only
    // when the line has no pages=.
    for (const std::string& name :
         params.pages ? *params.pages : withPlaylistElement(defaultTabsPages(), settings.playlistElement)) {
        plan.pages.push_back(Region{name, !resolves(name)});
    }
    if (params.titles) {
        plan.titles = params.pages ? *params.titles : titlesForPages(*params.titles, plan.pages);
    }

    plan.controls = typed(params.controls);
    plan.seekbar = typed(params.seekbar);
    plan.controlsEdge = plan.controls ? Edge::Bottom : Edge::None;
    plan.seekbarEdge = plan.seekbar ? Edge::Bottom : Edge::None;
    return plan;
}

}  // namespace

ShellPlan makePlan(const ShellSettings& settings, const LayoutParams& params,
                   const std::function<bool(const std::string&)>& resolves, const ElementIdentity& identity) {
    if (params.tabs) return makeTabsPlan(settings, params, resolves);

    ShellPlan plan;
    plan.meter = params.meter;
    const bool fromLine = settings.preset == Preset::LayoutLine;

    const auto byDefault = [&](const std::string& name) -> std::optional<Region> {
        if (resolves(name)) return Region{name, false};
        plan.leftOut.push_back(name);
        return std::nullopt;
    };
    const auto region = [&](const std::optional<std::string>& given,
                            const std::string& fallback) -> std::optional<Region> {
        if (fromLine && given) {
            if (given->empty()) return std::nullopt;
            return Region{*given, !resolves(*given)};
        }
        return byDefault(fallback);
    };

    // The sidebar's and the Playlist page's elements are Preferences choices
    // (P12-9): they stand in for the defaults, so a line's sidebar= or pages=
    // still wins.
    plan.sidebar = region(params.sidebar, settings.sidebarElement);
    plan.inspector = region(params.inspector, kDefaultInspector);
    plan.sidebarShown = plan.sidebar.has_value() && (fromLine || settings.sidebar);
    plan.inspectorShown = plan.inspector.has_value() && (fromLine || settings.inspector);

    if (fromLine && params.pages) {
        for (const std::string& name : *params.pages) plan.pages.push_back(Region{name, !resolves(name)});
    } else {
        for (const std::string& name : withPlaylistElement(defaultPages(), settings.playlistElement)) {
            if (auto page = byDefault(name)) plan.pages.push_back(*page);
        }
    }
    if (fromLine && params.titles) {
        plan.titles = params.pages ? *params.titles : titlesForPages(*params.titles, plan.pages);
    }

    plan.controls = region(params.controls, kDefaultControls);
    plan.seekbar = region(params.seekbar, kDefaultSeekbar);
    // Waveform on top: a column footer where Preferences put the controls, a
    // side only while shown (D401's fallback: the bar otherwise).
    if (plan.controls && settings.preset == Preset::WaveTop) {
        switch (settings.controlsPlace) {
            case ControlsPlace::Sidebar:
                if (plan.sidebarShown) plan.controlsColumn = Column::Sidebar;
                break;
            case ControlsPlace::Inspector:
                if (plan.inspectorShown) plan.controlsColumn = Column::Inspector;
                break;
            case ControlsPlace::Middle:
                plan.controlsColumn = Column::Middle;
                break;
            case ControlsPlace::Bar:
                break;
        }
    }
    plan.controlsEdge = (plan.controls && plan.controlsColumn == Column::None) ? Edge::Bottom : Edge::None;
    plan.seekbarEdge = !plan.seekbar ? Edge::None
                     : settings.preset == Preset::WaveTop ? Edge::Top : Edge::Bottom;

    for (const VisCandidate& candidate : visCandidates()) {
        const std::string name = candidate.element;
        if (std::find(settings.vis.begin(), settings.vis.end(), name) == settings.vis.end()) continue;
        if (resolves(name)) plan.paneVis.push_back(name);
        else plan.leftOut.push_back(name);
    }
    // Pane modes: Spectrogram only where it resolves; the visualisers of a
    // mode left behind are kept (paneKeep), so switching back is instant
    // (with versions that keep their stream while hidden), as long as the
    // pane stays: a mode with nothing in the pane removes
    // it, kept ones included (UI/JLShellColumn.h).
    plan.spectrogramAvailable = resolves(kSpectrogramElement);
    plan.paneMode = settings.paneMode;
    if (plan.paneMode != PaneMode::Vis && !plan.spectrogramAvailable) {
        plan.paneMode = PaneMode::Vis;
        plan.leftOut.push_back(kSpectrogramElement);
    }
    switch (plan.paneMode) {
        case PaneMode::Spectrogram:
            plan.pane = {kSpectrogramElement};
            break;
        case PaneMode::SpectrogramOverPages:
            plan.pane = plan.paneVis;
            plan.overlay = kSpectrogramElement;
            break;
        case PaneMode::Vis:
            plan.pane = plan.paneVis;
            break;
    }
    plan.paneKeep = plan.paneVis;
    if (plan.spectrogramAvailable) plan.paneKeep.push_back(kSpectrogramElement);

    // Drawers: one instance of each element, so a tab never repeats a side's
    // element, a page or (for the inspector) a sidebar tab. Compared by what
    // each name instantiates, so an alias of a shown element is shown too.
    const auto identityOf = [&](const std::string& name) {
        std::string id = identity ? identity(name) : std::string();
        return id.empty() ? name : id;
    };
    std::vector<std::string> shown;  // identities
    if (plan.sidebar) shown.push_back(identityOf(plan.sidebar->element));
    if (plan.inspector) shown.push_back(identityOf(plan.inspector->element));
    for (const Region& page : plan.pages) shown.push_back(identityOf(page.element));
    const auto drawer = [&](const std::optional<Region>& side, const std::optional<std::vector<std::string>>& given,
                            const std::vector<std::string>& stored) {
        std::vector<std::string> tabs;
        if (!side) return tabs;
        for (const std::string& name : (fromLine && given) ? *given : stored) {
            if (!resolves(name)) {
                plan.leftOut.push_back(name);
                continue;
            }
            const std::string id = identityOf(name);
            if (std::find(shown.begin(), shown.end(), id) != shown.end()) {
                plan.leftOut.push_back(name);
                continue;
            }
            tabs.push_back(name);
            shown.push_back(id);
        }
        return tabs;
    };
    plan.sidebarDrawer = drawer(plan.sidebar, params.sidebarDrawer, settings.sidebarDrawer);
    plan.inspectorDrawer = drawer(plan.inspector, params.inspectorDrawer, settings.inspectorDrawer);

    plan.look = settings.look;
    plan.corners = settings.corners;
    plan.glass = settings.glass;
    plan.titlebar = settings.titlebar;
    return plan;
}

const char* slotFor(Edge e) {
    switch (e) {
        case Edge::Top: return "top";
        case Edge::Bottom: return "bar";
        case Edge::None: break;
    }
    return "";
}

const char* columnName(Column column) {
    switch (column) {
        case Column::Sidebar: return "sidebar";
        case Column::Middle: return "middle";
        case Column::Inspector: return "inspector";
        case Column::None: break;
    }
    return "";
}

unsigned diff(const ShellPlan& built, const ShellPlan& target) {
    unsigned changes = 0;
    if (built.titlebar != target.titlebar) changes |= Chrome;
    if (built.look != target.look || built.corners != target.corners || built.glass != target.glass) {
        changes |= Restyle;
    }
    if (built.sidebarShown != target.sidebarShown) changes |= SidebarShown;
    if (built.sidebar != target.sidebar) changes |= SidebarElement;
    if (built.inspectorShown != target.inspectorShown) changes |= InspectorShown;
    if (built.inspector != target.inspector) changes |= InspectorElement;
    if (built.pages != target.pages || built.titles != target.titles) changes |= Pages;
    if (built.controls != target.controls || built.seekbar != target.seekbar ||
        built.controlsEdge != target.controlsEdge || built.seekbarEdge != target.seekbarEdge) {
        changes |= Band;
    }
    if (built.controlsColumn != target.controlsColumn) changes |= Controls;
    if (built.pane != target.pane || built.overlay != target.overlay || built.paneKeep != target.paneKeep ||
        built.paneMode != target.paneMode) {
        changes |= Pane;
    }
    if (built.sidebarDrawer != target.sidebarDrawer) changes |= SidebarDrawer;
    if (built.inspectorDrawer != target.inspectorDrawer) changes |= InspectorDrawer;
    return changes;
}

bool footerKept(const ShellPlan& built, const ShellPlan& target, unsigned changes) {
    const bool sideRebuilt = (target.controlsColumn == Column::Sidebar && (changes & SidebarElement)) ||
                             (target.controlsColumn == Column::Inspector && (changes & InspectorElement));
    return target.controlsColumn == built.controlsColumn && target.controls == built.controls && !sideRebuilt;
}

std::string describeChanges(unsigned changes) {
    static const struct {
        Change flag;
        const char* name;
    } names[] = {
        {Chrome, "chrome"},
        {Restyle, "restyle"},
        {SidebarShown, "sidebar-shown"},
        {SidebarElement, "sidebar-element"},
        {InspectorShown, "inspector-shown"},
        {InspectorElement, "inspector-element"},
        {SidebarDrawer, "sidebar-drawer"},
        {InspectorDrawer, "inspector-drawer"},
        {Pages, "pages"},
        {Band, "band"},
        {Controls, "controls"},
        {Pane, "pane"},
    };
    std::string out;
    for (const auto& entry : names) {
        if (!(changes & entry.flag)) continue;
        if (!out.empty()) out += ',';
        out += entry.name;
    }
    return out.empty() ? "none" : out;
}

}  // namespace jlshell
