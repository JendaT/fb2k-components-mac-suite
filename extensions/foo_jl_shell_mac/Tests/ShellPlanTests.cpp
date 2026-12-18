//
//  ShellPlanTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jlshell::makePlan, diff and footerKept: the
//  precedence rules of D347/D348 and what a live change rebuilds.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellPlan.h"

#include <cstdio>
#include <cstring>
#include <map>
#include <set>

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(cond)                                                              \
    do {                                                                         \
        ++g_checks;                                                              \
        if (!(cond)) {                                                           \
            ++g_failures;                                                        \
            std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);          \
        }                                                                        \
    } while (0)

using namespace jlshell;
using Names = std::vector<std::string>;

// Everything the shell knows by name resolves, except the names in `missing`.
static std::function<bool(const std::string&)> resolverMissing(std::set<std::string> missing = {}) {
    return [missing](const std::string& name) { return missing.count(name) == 0; };
}

static ShellSettings withPreset(Preset preset) {
    ShellSettings s;
    s.preset = preset;
    return s;
}

static Names elements(const std::vector<Region>& regions) {
    Names out;
    for (const Region& r : regions) out.push_back(r.element);
    return out;
}

static bool isRegion(const std::optional<Region>& r, const char* element, bool placeholder = false) {
    return r && r->element == element && r->placeholder == placeholder;
}

// The inspector's pages (B2): these elements in this order, the ones in
// `placeholders` typed in the line and not installed.
static bool isPages(const std::vector<Region>& pages, const Names& names, const std::set<std::string>& placeholders = {}) {
    if (elements(pages) != names) return false;
    for (const Region& r : pages) {
        if (r.placeholder != (placeholders.count(r.element) > 0)) return false;
    }
    return true;
}

static const Names kInspectorDefault{"biography", "jl_fileinfo"};

static void testBarBottomDefaults() {
    const ShellPlan p = makePlan(withPreset(Preset::BarBottom), parseLayoutParams({}), resolverMissing());
    CHECK(!p.tabs);
    CHECK(!p.meter);
    CHECK(isRegion(p.sidebar, "plorg"));
    CHECK(isPages(p.inspector, kInspectorDefault));
    CHECK(p.sidebarShown && p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext"}));
    CHECK(p.titles.empty());
    CHECK(isRegion(p.controls, "playback_controls"));
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK(p.controlsEdge == Edge::Bottom);
    CHECK(p.controlsColumn == Column::None);
    CHECK(p.seekbarEdge == Edge::Bottom);
    CHECK((p.pane == Names{"spectrum", "vectorscope"}));
    CHECK(p.look == Look::Solid);
    CHECK(p.corners == Corners::Standard && p.glass == GlassStyle::Frosted);
    CHECK(p.titlebar == Titlebar::FullBleed);
    CHECK((p.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK(p.paneMode == PaneMode::Vis);
    CHECK((p.paneVis == Names{"spectrum", "vectorscope"}));
    CHECK(p.overlay.empty());
    CHECK((p.paneKeep == Names{"spectrum", "vectorscope", "spectrogram"}));
    CHECK(p.spectrogramAvailable);
    CHECK(p.leftOut.empty());
}

static void testWaveTopEdges() {
    const ShellPlan p = makePlan(withPreset(Preset::WaveTop), parseLayoutParams({}), resolverMissing());
    CHECK(p.seekbarEdge == Edge::Top);
    CHECK(p.controlsEdge == Edge::Bottom);
    CHECK(p.controlsColumn == Column::None);  // the default place is the bar (D401)
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK(isRegion(p.controls, "playback_controls"));
    CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext"}));
}

static void testLayoutLineEdges() {
    const ShellPlan p = makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({}), resolverMissing());
    CHECK(p.seekbarEdge == Edge::Bottom);
    CHECK(p.controlsEdge == Edge::Bottom);
}

static void testEdgeNoneExactlyWhenAbsent() {
    const ShellPlan p = makePlan(withPreset(Preset::WaveTop), parseLayoutParams({}),
                                 resolverMissing({"playback_controls", "waveform-seekbar"}));
    CHECK(!p.controls && p.controlsEdge == Edge::None);
    CHECK(!p.seekbar && p.seekbarEdge == Edge::None);
    const ShellPlan line = makePlan(withPreset(Preset::LayoutLine),
                                    parseLayoutParams({{"controls", "none"}, {"seekbar", ""}}), resolverMissing());
    CHECK(!line.controls && line.controlsEdge == Edge::None);
    CHECK(!line.seekbar && line.seekbarEdge == Edge::None);
}

static void testUnresolvedLeftOutUnderPresets() {
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop}) {
        const ShellPlan p = makePlan(withPreset(preset), parseLayoutParams({}),
                                     resolverMissing({"plorg", "albumart_ext", "biography", "jl_fileinfo", "vectorscope"}));
        CHECK(!p.sidebar && !p.sidebarShown);
        CHECK(p.inspector.empty() && !p.inspectorShown);
        CHECK((elements(p.pages) == Names{"simplaylist"}));
        CHECK((p.pane == Names{"spectrum"}));
        CHECK((p.leftOut == Names{"plorg", "biography", "jl_fileinfo", "albumart_ext", "vectorscope"}));
        for (const Region& r : p.pages) CHECK(!r.placeholder);
    }
}

static void testUnresolvedPlaceholdersUnderLayoutLine() {
    const ShellPlan p = makePlan(withPreset(Preset::LayoutLine),
                                 parseLayoutParams({{"sidebar", "foo"}, {"pages", "simplaylist,bar"},
                                                    {"inspector", "baz"}, {"controls", "qux"},
                                                    {"seekbar", "waveform-seekbar"}}),
                                 resolverMissing({"foo", "bar", "baz", "qux"}));
    CHECK(isRegion(p.sidebar, "foo", true));
    CHECK(isPages(p.inspector, {"baz"}, {"baz"}));
    CHECK(p.sidebarShown && p.inspectorShown);
    CHECK(p.pages.size() == 2);
    CHECK(p.pages.size() == 2 && !p.pages[0].placeholder && p.pages[1].element == "bar" && p.pages[1].placeholder);
    CHECK(isRegion(p.controls, "qux", true));
    CHECK(p.controlsEdge == Edge::Bottom);
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK(p.leftOut.empty());
}

static void testLayoutLineMissingKeysGetDefaults() {
    // Only pages= and titles= given: the rest are the defaults that resolve.
    const ShellPlan p = makePlan(withPreset(Preset::LayoutLine),
                                 parseLayoutParams({{"pages", "simplaylist,spectrum"}, {"titles", "List,Spec"}}),
                                 resolverMissing({"biography", "jl_fileinfo"}));
    CHECK(isRegion(p.sidebar, "plorg"));
    CHECK(p.inspector.empty() && !p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "spectrum"}));
    CHECK((p.titles == Names{"List", "Spec"}));
    CHECK(isRegion(p.controls, "playback_controls"));
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK((p.leftOut == Names{"biography", "jl_fileinfo"}));

    // No pages= key: the default pages, filtered.
    const ShellPlan q = makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"sidebar", "none"}}),
                                 resolverMissing({"albumart_ext"}));
    CHECK(!q.sidebar && !q.sidebarShown);
    CHECK((elements(q.pages) == Names{"simplaylist"}));

    // pages=none: no pages at all.
    const ShellPlan r = makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"pages", "none"}}),
                                 resolverMissing());
    CHECK(r.pages.empty());
}

static void testCheckboxesIgnoredUnderLayoutLine() {
    ShellSettings s = withPreset(Preset::LayoutLine);
    s.sidebar = false;
    s.inspector = false;
    const ShellPlan p = makePlan(s, parseLayoutParams({}), resolverMissing());
    CHECK(p.sidebarShown && p.inspectorShown);

    // Under a preset the same settings hide them, and the regions stay.
    s.preset = Preset::BarBottom;
    const ShellPlan q = makePlan(s, parseLayoutParams({}), resolverMissing());
    CHECK(isRegion(q.sidebar, "plorg") && !q.sidebarShown);
    CHECK(isPages(q.inspector, kInspectorDefault) && !q.inspectorShown);
}

static void testRegionKeysIgnoredUnderPresets() {
    const LayoutParams line = parseLayoutParams({{"sidebar", "none"}, {"pages", "spectrum"}, {"titles", "X"},
                                                 {"inspector", "queue_manager"}, {"controls", "none"},
                                                 {"seekbar", "none"}});
    const ShellPlan withKeys = makePlan(withPreset(Preset::BarBottom), line, resolverMissing());
    const ShellPlan without = makePlan(withPreset(Preset::BarBottom), parseLayoutParams({}), resolverMissing());
    CHECK(diff(without, withKeys) == 0);
    CHECK(isRegion(withKeys.sidebar, "plorg"));
    CHECK(withKeys.titles.empty());
}

static void testPreferencesApplyInEveryWindowPreset() {
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        ShellSettings s = withPreset(preset);
        s.look = Look::Solid;
        s.corners = Corners::Large;
        s.glass = GlassStyle::Clear;
        s.titlebar = Titlebar::Standard;
        s.vis = {"vectorscope"};
        const ShellPlan p = makePlan(s, parseLayoutParams({{"chrome", "fullbleed"}}), resolverMissing());
        CHECK(p.look == Look::Solid);
        CHECK(p.corners == Corners::Large && p.glass == GlassStyle::Clear);
        CHECK(p.titlebar == Titlebar::Standard);
        for (Titlebar t : {Titlebar::FullBleed, Titlebar::Compact}) {
            s.titlebar = t;
            CHECK(makePlan(s, parseLayoutParams({{"chrome", "standard"}}), resolverMissing()).titlebar == t);
        }
        CHECK((p.pane == Names{"vectorscope"}));
    }
    ShellSettings none;
    none.vis.clear();
    CHECK(makePlan(none, parseLayoutParams({}), resolverMissing()).pane.empty());
}

static void testMeterFromLine() {
    CHECK(makePlan(ShellSettings(), parseLayoutParams({{"meter", "1"}}), resolverMissing()).meter);
    CHECK(!makePlan(ShellSettings(), parseLayoutParams({}), resolverMissing()).meter);
    CHECK(makePlan(ShellSettings(), parseLayoutParams({{"mode", "tabs"}, {"meter", "1"}}), resolverMissing()).meter);
}

static void testTabsModeAsIn020() {
    // Settings must not matter in tabs mode (the Playlist page's element
    // aside, testPlaylistChoicesInTabsMode).
    ShellSettings s = withPreset(Preset::WaveTop);
    s.look = Look::Solid;
    s.sidebar = false;
    s.corners = Corners::Large;
    s.glass = GlassStyle::Clear;
    s.titlebar = Titlebar::Compact;  // tabs mode keeps foobar2000's titlebar (P13c)

    const ShellPlan p = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), resolverMissing({"spectrum"}));
    CHECK(p.tabs);
    CHECK(!p.meter);
    CHECK(!p.sidebar && p.inspector.empty() && !p.controls && !p.seekbar);
    CHECK(!p.sidebarShown && !p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext", "spectrum"}));
    CHECK(p.pages.size() == 3 && p.pages[2].placeholder);  // 0.2.0 showed a placeholder
    CHECK(p.titles.empty());
    CHECK(p.pane.empty());
    CHECK(p.paneMode == PaneMode::Vis && p.paneVis.empty() && p.overlay.empty() && p.paneKeep.empty());
    CHECK(!p.spectrogramAvailable);
    CHECK(p.sidebarDrawer.empty() && p.inspectorDrawer.empty());
    CHECK(p.titlebar == Titlebar::Standard);
    CHECK(p.look == Look::Glass);
    CHECK(p.corners == Corners::Standard && p.glass == GlassStyle::Frosted);  // the look variants are window mode's (D371)
    CHECK(p.leftOut.empty());

    const ShellPlan q = makePlan(s, parseLayoutParams({{"mode", "tabs"}, {"sidebar", "plorg"}, {"controls", "foo"},
                                                       {"seekbar", "waveform-seekbar"}, {"titles", "A,B"}}),
                                 resolverMissing({"foo"}));
    CHECK(isRegion(q.sidebar, "plorg") && q.sidebarShown);
    CHECK(isRegion(q.controls, "foo", true));
    CHECK(q.controlsEdge == Edge::Bottom && q.seekbarEdge == Edge::Bottom);
    CHECK((q.titles == Names{"A", "B"}));

    // Tabs mode has no drawers, whatever the line or Preferences say.
    const ShellPlan d = makePlan(ShellSettings(), parseLayoutParams({{"mode", "tabs"}, {"sidebar", "plorg"},
                                                                     {"inspector", "biography"},
                                                                     {"sidebar_drawer", "queue_manager"},
                                                                     {"inspector_drawer", "cloud_browser"}}),
                                 resolverMissing());
    CHECK(d.sidebar && isPages(d.inspector, {"biography"}));
    CHECK(d.sidebarDrawer.empty() && d.inspectorDrawer.empty());
}

// --- drawers (P12) ---------------------------------------------------------

static void testDrawerDefaultsResolve() {
    // Album List missing: Library is left out, Queue stays.
    const ShellPlan p = makePlan(ShellSettings(), parseLayoutParams({}), resolverMissing({"albumlist"}));
    CHECK((p.sidebarDrawer == Names{"queue_manager"}));
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK((p.leftOut == Names{"albumlist"}));

    // None of a drawer's tabs resolves: an empty drawer, all left out.
    const ShellPlan q = makePlan(ShellSettings(), parseLayoutParams({}),
                                 resolverMissing({"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK(q.inspectorDrawer.empty());
    CHECK((q.leftOut == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));

    // The stored lists, in their order.
    ShellSettings s;
    s.sidebarDrawer = {"albumlist", "queue_manager"};
    s.inspectorDrawer = {"cloud_browser"};
    const ShellPlan r = makePlan(s, parseLayoutParams({}), resolverMissing());
    CHECK((r.sidebarDrawer == Names{"albumlist", "queue_manager"}));
    CHECK((r.inspectorDrawer == Names{"cloud_browser"}));
    s.sidebarDrawer.clear();
    CHECK(makePlan(s, parseLayoutParams({}), resolverMissing()).sidebarDrawer.empty());
}

static void testDrawerNeedsItsSide() {
    // No sidebar region (its default doesn't resolve): no sidebar drawer, and
    // its tabs aren't even looked at.
    const ShellPlan p = makePlan(ShellSettings(), parseLayoutParams({}), resolverMissing({"plorg"}));
    CHECK(!p.sidebar && p.sidebarDrawer.empty());
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK((p.leftOut == Names{"plorg"}));

    // sidebar=none / inspector= in the line: no drawers there.
    const ShellPlan q = makePlan(withPreset(Preset::LayoutLine),
                                 parseLayoutParams({{"sidebar", "none"}, {"inspector", ""},
                                                    {"sidebar_drawer", "queue_manager"}}),
                                 resolverMissing());
    CHECK(!q.sidebar && q.sidebarDrawer.empty());
    CHECK(q.inspector.empty() && q.inspectorDrawer.empty());

    // A hidden side keeps its list (its drawer comes back with it).
    ShellSettings hidden;
    hidden.sidebar = false;
    hidden.inspector = false;
    const ShellPlan r = makePlan(hidden, parseLayoutParams({}), resolverMissing());
    CHECK(!r.sidebarShown && !r.inspectorShown);
    CHECK((r.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((r.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));

    // A placeholder side (typed in the line, not installed) still has its drawer.
    const ShellPlan t = makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"sidebar", "foo"}}),
                                 resolverMissing({"foo"}));
    CHECK(isRegion(t.sidebar, "foo", true));
    CHECK((t.sidebarDrawer == Names{"queue_manager", "albumlist"}));
}

static void testDrawerLineKeys() {
    ShellSettings stored;
    stored.sidebarDrawer = {"albumlist"};
    stored.inspectorDrawer = {"cloud_browser", "tidal-browser"};
    const LayoutParams line = parseLayoutParams({{"sidebar_drawer", "queue_manager,playlist-picker,spectrum,x"}});

    // Under a preset the line's keys don't count.
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop}) {
        ShellSettings s = stored;
        s.preset = preset;
        const ShellPlan p = makePlan(s, line, resolverMissing());
        CHECK((p.sidebarDrawer == Names{"albumlist"}));
        CHECK((p.inspectorDrawer == Names{"cloud_browser", "tidal-browser"}));
    }

    // Under "From the layout line" a key the line sets wins, uncapped and
    // with any element; a key it leaves out gets the stored list.
    ShellSettings s = stored;
    s.preset = Preset::LayoutLine;
    const ShellPlan p = makePlan(s, line, resolverMissing({"x"}));
    CHECK((p.sidebarDrawer == Names{"queue_manager", "playlist-picker", "spectrum"}));
    CHECK((p.inspectorDrawer == Names{"cloud_browser", "tidal-browser"}));
    // An unresolved line name is left out, not a placeholder.
    CHECK((p.leftOut == Names{"x"}));

    // sidebar_drawer=none: no drawer, under the line only.
    const LayoutParams none = parseLayoutParams({{"sidebar_drawer", "none"}, {"inspector_drawer", ""}});
    const ShellPlan q = makePlan(s, none, resolverMissing());
    CHECK(q.sidebarDrawer.empty() && q.inspectorDrawer.empty());
    CHECK((makePlan(stored, none, resolverMissing()).sidebarDrawer == Names{"albumlist"}));
}

static void testDrawerOneInstanceEach() {
    ShellSettings s = withPreset(Preset::LayoutLine);
    s.sidebarDrawer = {"queue_manager", "albumlist"};
    s.inspectorDrawer = {"lastfm_scrobbler", "tidal-browser", "cloud_browser"};

    // A side's element: queue_manager in the sidebar drops it from the sidebar
    // drawer; cloud_browser in the inspector drops it from the inspector drawer.
    const ShellPlan p = makePlan(s, parseLayoutParams({{"sidebar", "queue_manager"}, {"inspector", "cloud_browser"}}),
                                 resolverMissing());
    CHECK((p.sidebarDrawer == Names{"albumlist"}));
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser"}));
    CHECK((p.leftOut == Names{"queue_manager", "cloud_browser"}));

    // The other side's element counts too.
    const ShellPlan q = makePlan(s, parseLayoutParams({{"inspector", "albumlist"}}), resolverMissing());
    CHECK((q.sidebarDrawer == Names{"queue_manager"}));
    CHECK((q.leftOut == Names{"albumlist"}));

    // A page.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"pages", "simplaylist,tidal-browser"}}), resolverMissing());
    CHECK((r.inspectorDrawer == Names{"lastfm_scrobbler", "cloud_browser"}));
    CHECK((r.leftOut == Names{"tidal-browser"}));

    // A sidebar tab is not repeated in the inspector drawer.
    const ShellPlan t = makePlan(s, parseLayoutParams({{"sidebar_drawer", "queue_manager,cloud_browser"}}),
                                 resolverMissing());
    CHECK((t.sidebarDrawer == Names{"queue_manager", "cloud_browser"}));
    CHECK((t.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser"}));
    CHECK((t.leftOut == Names{"cloud_browser"}));

    // Nor in its own drawer (the line isn't deduplicated by the parser).
    const ShellPlan u = makePlan(s, parseLayoutParams({{"sidebar_drawer", "albumlist,albumlist"}}), resolverMissing());
    CHECK((u.sidebarDrawer == Names{"albumlist"}));
    CHECK((u.leftOut == Names{"albumlist"}));
}

// What the UI layer's identity does: a component's aliases give the same
// text (its GUID); a name nothing answers to gives "".
static ElementIdentity aliasIdentity() {
    return [](const std::string& name) -> std::string {
        static const std::map<std::string, std::string> ids{
            {"plorg", "{P}"},         {"playlist_organizer", "{P}"}, {"Playlist Organizer", "{P}"},
            {"queue_manager", "{Q}"}, {"Queue Manager", "{Q}"},      {"QueueManager", "{Q}"},
            {"albumlist", "{A}"},     {"album-list", "{A}"},         {"cloud_browser", "{C}"},
            {"lastfm_scrobbler", "{L}"},
        };
        const auto it = ids.find(name);
        return it == ids.end() ? std::string() : it->second;
    };
}

static void testDrawerOneInstanceByIdentity() {
    ShellSettings s = withPreset(Preset::LayoutLine);
    s.sidebarDrawer = {"queue_manager", "albumlist"};
    s.inspectorDrawer = {"lastfm_scrobbler", "tidal-browser", "cloud_browser"};

    // An alias of the sidebar's element, a tab named twice under two names,
    // and the other drawer naming a sidebar tab by an alias.
    const LayoutParams line = parseLayoutParams({{"sidebar_drawer", "playlist_organizer,Queue Manager,queue_manager"},
                                                 {"inspector_drawer", "QueueManager,lastfm_scrobbler"}});
    const ShellPlan p = makePlan(s, line, resolverMissing(), aliasIdentity());
    CHECK((p.sidebarDrawer == Names{"Queue Manager"}));
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler"}));
    CHECK((p.leftOut == Names{"playlist_organizer", "queue_manager", "QueueManager"}));

    // Without an identity every name is its own element (the strings differ).
    const ShellPlan q = makePlan(s, line, resolverMissing());
    CHECK((q.sidebarDrawer == Names{"playlist_organizer", "Queue Manager", "queue_manager"}));
    CHECK((q.inspectorDrawer == Names{"QueueManager", "lastfm_scrobbler"}));
    CHECK(q.leftOut.empty());

    // A page and a side named by an alias drop the stored tabs they show.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"pages", "simplaylist,album-list"}, {"inspector", "Playlist Organizer"}}),
                                 resolverMissing(), aliasIdentity());
    CHECK((r.sidebarDrawer == Names{"queue_manager"}));
    CHECK((r.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK((r.leftOut == Names{"albumlist"}));
    const ShellPlan t = makePlan(s, parseLayoutParams({{"inspector_drawer", "plorg,cloud_browser"}}), resolverMissing(),
                                 aliasIdentity());
    CHECK((t.inspectorDrawer == Names{"cloud_browser"}));
    CHECK((t.leftOut == Names{"plorg"}));

    // A name the identity doesn't know ("") is compared as itself.
    const ShellPlan u = makePlan(s, parseLayoutParams({{"sidebar_drawer", "x-panel,x-panel,tidal-browser"}}), resolverMissing(),
                                 aliasIdentity());
    CHECK((u.sidebarDrawer == Names{"x-panel", "tidal-browser"}));
    CHECK((u.inspectorDrawer == Names{"lastfm_scrobbler", "cloud_browser"}));
    CHECK((u.leftOut == Names{"x-panel", "tidal-browser"}));

    // An unresolved name is left out before its identity is asked for.
    const ShellPlan v = makePlan(s, parseLayoutParams({{"sidebar_drawer", "Queue Manager"}}), resolverMissing({"Queue Manager"}),
                                 aliasIdentity());
    CHECK(v.sidebarDrawer.empty());
    CHECK((v.leftOut == Names{"Queue Manager"}));
}

// --- pane modes (P12-5) -----------------------------------------------------

static ShellPlan modePlan(PaneMode mode, Names vis, std::set<std::string> missing = {}) {
    ShellSettings s;
    s.paneMode = mode;
    s.vis = vis;
    return makePlan(s, parseLayoutParams({}), resolverMissing(missing));
}

static void testPaneModes() {
    const Names both{"spectrum", "vectorscope"};
    const Names keepAll{"spectrum", "vectorscope", "spectrogram"};
    const std::set<std::string> noSpectrogram{"spectrogram"};

    // (a) Spectrum and Vectorscope.
    ShellPlan p = modePlan(PaneMode::Vis, both);
    CHECK(p.paneMode == PaneMode::Vis && p.pane == both && p.overlay.empty() && p.paneKeep == keepAll);
    p = modePlan(PaneMode::Vis, both, noSpectrogram);
    CHECK(p.paneMode == PaneMode::Vis && p.pane == both && p.overlay.empty() && p.paneKeep == both);
    CHECK(!p.spectrogramAvailable && p.leftOut.empty());  // not asked for, so not left out
    p = modePlan(PaneMode::Vis, {});
    CHECK(p.pane.empty() && p.overlay.empty() && (p.paneKeep == Names{"spectrogram"}));
    p = modePlan(PaneMode::Vis, {}, noSpectrogram);
    CHECK(p.pane.empty() && p.overlay.empty() && p.paneKeep.empty() && p.paneVis.empty());

    // (b) Spectrogram in the pane; Spectrum and Vectorscope kept.
    p = modePlan(PaneMode::Spectrogram, both);
    CHECK(p.paneMode == PaneMode::Spectrogram && (p.pane == Names{"spectrogram"}) && p.overlay.empty());
    CHECK(p.paneVis == both && p.paneKeep == keepAll && p.leftOut.empty());
    p = modePlan(PaneMode::Spectrogram, {});
    CHECK((p.pane == Names{"spectrogram"}) && (p.paneKeep == Names{"spectrogram"}) && p.paneVis.empty());
    p = modePlan(PaneMode::Spectrogram, both, noSpectrogram);
    CHECK(p.paneMode == PaneMode::Vis && p.pane == both && p.overlay.empty() && p.paneKeep == both);
    CHECK((p.leftOut == Names{"spectrogram"}));
    p = modePlan(PaneMode::Spectrogram, {}, noSpectrogram);
    CHECK(p.paneMode == PaneMode::Vis && p.pane.empty() && p.paneKeep.empty() && (p.leftOut == Names{"spectrogram"}));

    // (c) Spectrogram over the pages, (a) in the pane.
    p = modePlan(PaneMode::SpectrogramOverPages, both);
    CHECK(p.paneMode == PaneMode::SpectrogramOverPages && p.pane == both && p.overlay == "spectrogram");
    CHECK(p.paneKeep == keepAll && p.leftOut.empty());
    p = modePlan(PaneMode::SpectrogramOverPages, {});  // vis none: no pane item, the overlay alone
    CHECK(p.pane.empty() && p.overlay == "spectrogram" && (p.paneKeep == Names{"spectrogram"}));
    p = modePlan(PaneMode::SpectrogramOverPages, both, noSpectrogram);
    CHECK(p.paneMode == PaneMode::Vis && p.pane == both && p.overlay.empty() && (p.leftOut == Names{"spectrogram"}));
    p = modePlan(PaneMode::SpectrogramOverPages, {}, noSpectrogram);
    CHECK(p.paneMode == PaneMode::Vis && p.pane.empty() && p.overlay.empty() && (p.leftOut == Names{"spectrogram"}));

    // One of the pair: the kept list follows what is enabled and resolves.
    p = modePlan(PaneMode::Spectrogram, {"vectorscope"});
    CHECK((p.paneVis == Names{"vectorscope"}) && (p.paneKeep == Names{"vectorscope", "spectrogram"}));
    p = modePlan(PaneMode::SpectrogramOverPages, both, {"vectorscope"});
    CHECK((p.pane == Names{"spectrum"}) && (p.paneKeep == Names{"spectrum", "spectrogram"}));
    CHECK((p.leftOut == Names{"vectorscope"}));
    // Both missing: the visualisers first, then Spectrogram.
    p = modePlan(PaneMode::Spectrogram, both, {"vectorscope", "spectrogram"});
    CHECK(p.paneMode == PaneMode::Vis && (p.pane == Names{"spectrum"}));
    CHECK((p.leftOut == Names{"vectorscope", "spectrogram"}));
}

static void testPaneModeInEveryWindowPreset() {
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        ShellSettings s = withPreset(preset);
        s.paneMode = PaneMode::SpectrogramOverPages;
        const ShellPlan p = makePlan(s, parseLayoutParams({{"pages", "simplaylist"}}), resolverMissing());
        CHECK(p.paneMode == PaneMode::SpectrogramOverPages && p.overlay == "spectrogram");
    }
    // Tabs mode: no pane, whatever is stored.
    ShellSettings s;
    s.paneMode = PaneMode::Spectrogram;
    const ShellPlan t = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), resolverMissing());
    CHECK(t.paneMode == PaneMode::Vis && t.pane.empty() && t.overlay.empty() && t.paneKeep.empty());
}

static void testSlotFor() {
    CHECK(std::strcmp(slotFor(Edge::Top), "top") == 0);
    CHECK(std::strcmp(slotFor(Edge::Bottom), "bar") == 0);
    CHECK(std::strcmp(slotFor(Edge::None), "") == 0);
}

// --- element choices (P12-9) -------------------------------------------------

static ShellSettings withChoices(Preset preset, const char* sidebar, const char* playlist) {
    ShellSettings s = withPreset(preset);
    s.sidebarElement = sidebar;
    s.playlistElement = playlist;
    return s;
}

static void testChoiceDefaultsMatchPlanDefaults() {
    // The first choices are the elements the presets showed before P12-9.
    CHECK(std::strcmp(sidebarElementChoices().front().element, kDefaultSidebar) == 0);
    CHECK(playlistElementChoices().front().element == defaultPages().front());
    CHECK(playlistElementChoices().front().element == defaultTabsPages().front());
}

static void testPlaylistChoicesUnderPresets() {
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop}) {
        const ShellPlan p =
            makePlan(withChoices(preset, "playlist-picker", "playlist"), parseLayoutParams({}), resolverMissing());
        CHECK(isRegion(p.sidebar, "playlist-picker") && p.sidebarShown);
        CHECK((elements(p.pages) == Names{"playlist", "albumart_ext"}));
        CHECK(p.titles.empty());  // built-in labels: the first page stays "Playlist"
        CHECK(isPages(p.inspector, kInspectorDefault));
        CHECK((p.sidebarDrawer == Names{"queue_manager", "albumlist"}));
        CHECK(p.leftOut.empty());

        // Each alone.
        const ShellPlan q = makePlan(withChoices(preset, "playlist-picker", "simplaylist"), parseLayoutParams({}),
                                     resolverMissing());
        CHECK(isRegion(q.sidebar, "playlist-picker"));
        CHECK((elements(q.pages) == Names{"simplaylist", "albumart_ext"}));
        const ShellPlan r =
            makePlan(withChoices(preset, "plorg", "playlist"), parseLayoutParams({}), resolverMissing());
        CHECK(isRegion(r.sidebar, "plorg"));
        CHECK((elements(r.pages) == Names{"playlist", "albumart_ext"}));

        // The sidebar checkbox still hides the chosen element; its region stays.
        ShellSettings hidden = withChoices(preset, "playlist-picker", "playlist");
        hidden.sidebar = false;
        const ShellPlan t = makePlan(hidden, parseLayoutParams({}), resolverMissing());
        CHECK(isRegion(t.sidebar, "playlist-picker") && !t.sidebarShown);

        // A chosen element that doesn't resolve is left out like a default;
        // the default it replaced doesn't come back.
        const ShellPlan u = makePlan(withChoices(preset, "playlist-picker", "playlist"), parseLayoutParams({}),
                                     resolverMissing({"playlist-picker", "playlist"}));
        CHECK(!u.sidebar && !u.sidebarShown && u.sidebarDrawer.empty());
        CHECK((elements(u.pages) == Names{"albumart_ext"}));
        CHECK((u.leftOut == Names{"playlist-picker", "playlist"}));

        // The line's keys still don't count under a preset.
        const ShellPlan v = makePlan(withChoices(preset, "playlist-picker", "playlist"),
                                     parseLayoutParams({{"sidebar", "plorg"}, {"pages", "simplaylist"}}),
                                     resolverMissing());
        CHECK(isRegion(v.sidebar, "playlist-picker"));
        CHECK((elements(v.pages) == Names{"playlist", "albumart_ext"}));
    }
}

static void testPlaylistChoicesUnderLayoutLine() {
    const ShellSettings s = withChoices(Preset::LayoutLine, "playlist-picker", "playlist");

    // Keys the line leaves out: the choices fill in.
    const ShellPlan p = makePlan(s, parseLayoutParams({}), resolverMissing());
    CHECK(isRegion(p.sidebar, "playlist-picker"));
    CHECK((elements(p.pages) == Names{"playlist", "albumart_ext"}));
    const ShellPlan q = makePlan(s, parseLayoutParams({{"inspector", "queue_manager"}, {"titles", "List,Art"}}),
                                 resolverMissing());
    CHECK(isRegion(q.sidebar, "playlist-picker"));
    CHECK((elements(q.pages) == Names{"playlist", "albumart_ext"}));
    CHECK((q.titles == Names{"List", "Art"}));

    // An explicit sidebar= or pages= wins, even when it names the default.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"sidebar", "plorg"}, {"pages", "simplaylist,albumart_ext"}}),
                                 resolverMissing());
    CHECK(isRegion(r.sidebar, "plorg"));
    CHECK((elements(r.pages) == Names{"simplaylist", "albumart_ext"}));
    const ShellPlan t = makePlan(s, parseLayoutParams({{"pages", "albumart_ext,spectrum"}}), resolverMissing());
    CHECK(isRegion(t.sidebar, "playlist-picker"));
    CHECK((elements(t.pages) == Names{"albumart_ext", "spectrum"}));
    const ShellPlan u = makePlan(s, parseLayoutParams({{"sidebar", "none"}, {"pages", "none"}}), resolverMissing());
    CHECK(!u.sidebar && u.pages.empty());

    // Not installed: left out (no placeholder), as a default would be.
    const ShellPlan v = makePlan(s, parseLayoutParams({}), resolverMissing({"playlist-picker"}));
    CHECK(!v.sidebar);
    CHECK((v.leftOut == Names{"playlist-picker"}));
}

static void testPlaylistChoicesInTabsMode() {
    const ShellSettings s = withChoices(Preset::BarBottom, "playlist-picker", "playlist");

    // The Playlist page's element replaces simplaylist in tabs mode's default
    // pages; the sidebar has no default there, so its choice changes nothing.
    const ShellPlan p = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), resolverMissing());
    CHECK(p.tabs);
    CHECK((elements(p.pages) == Names{"playlist", "albumart_ext", "spectrum"}));
    CHECK(p.titles.empty());
    CHECK(!p.sidebar && !p.sidebarShown);

    // pages= and sidebar= in the line win, in every preset.
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        ShellSettings t = s;
        t.preset = preset;
        const ShellPlan q = makePlan(t, parseLayoutParams({{"mode", "tabs"}, {"pages", "simplaylist,plorg"},
                                                           {"sidebar", "plorg"}}),
                                     resolverMissing());
        CHECK((elements(q.pages) == Names{"simplaylist", "plorg"}));
        CHECK(isRegion(q.sidebar, "plorg"));
    }

    // A chosen element that doesn't resolve gets a placeholder, as 0.2.0's
    // tabs-mode pages do.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), resolverMissing({"playlist"}));
    CHECK(r.pages.size() == 3 && r.pages[0].element == "playlist" && r.pages[0].placeholder);
    CHECK(r.leftOut.empty());
}

// A hypothetical alias of foobar2000's playlist list and of its playlist
// view, as the UI layer's identity (the element's GUID) would report them.
static ElementIdentity coreAliasIdentity() {
    return [](const std::string& name) -> std::string {
        static const std::map<std::string, std::string> ids{
            {"playlist-picker", "{PP}"}, {"playlist-list-alias", "{PP}"},
            {"playlist", "{PV}"},        {"playlist-view-alias", "{PV}"},
            {"plorg", "{P}"},
        };
        const auto it = ids.find(name);
        return it == ids.end() ? std::string() : it->second;
    };
}

// --- the inspector's pages (B2: Biography and File Info) -------------------

static void testInspectorDefaultList() {
    CHECK(std::strcmp(kDefaultInspector, "biography,jl_fileinfo") == 0);
    CHECK(defaultInspector() == kInspectorDefault);
    // Every window preset, and a line without inspector=: both pages, in order.
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        const ShellPlan p = makePlan(withPreset(preset), parseLayoutParams({}), resolverMissing());
        CHECK(isPages(p.inspector, kInspectorDefault));
        CHECK(p.inspectorShown);
        CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
        CHECK(p.leftOut.empty());
        // The checkbox hides the whole list; the pages stay in the plan.
        ShellSettings hidden = withPreset(preset);
        hidden.inspector = false;
        const ShellPlan q = makePlan(hidden, parseLayoutParams({}), resolverMissing());
        CHECK(isPages(q.inspector, kInspectorDefault));
        CHECK(q.inspectorShown == (preset == Preset::LayoutLine));
    }
}

static void testInspectorDefaultEntryMissing() {
    // M6, a default entry: one that doesn't resolve is left out on its own,
    // so without SimPlaylist's File Info the default is Biography alone.
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        const ShellPlan p = makePlan(withPreset(preset), parseLayoutParams({}), resolverMissing({"jl_fileinfo"}));
        CHECK(isPages(p.inspector, {"biography"}));
        CHECK(p.inspectorShown);
        CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
        CHECK((p.leftOut == Names{"jl_fileinfo"}));

        const ShellPlan q = makePlan(withPreset(preset), parseLayoutParams({}), resolverMissing({"biography"}));
        CHECK(isPages(q.inspector, {"jl_fileinfo"}));
        CHECK(q.inspectorShown);
        CHECK((q.leftOut == Names{"biography"}));

        // Neither: no inspector, so no drawer either.
        const ShellPlan r =
            makePlan(withPreset(preset), parseLayoutParams({}), resolverMissing({"biography", "jl_fileinfo"}));
        CHECK(r.inspector.empty() && !r.inspectorShown && r.inspectorDrawer.empty());
        CHECK((r.leftOut == Names{"biography", "jl_fileinfo"}));
    }
    // Under a preset the line's inspector= doesn't count, so the default rule applies.
    const ShellPlan t = makePlan(withPreset(Preset::BarBottom),
                                 parseLayoutParams({{"inspector", "biography,jl_fileinfo"}}),
                                 resolverMissing({"jl_fileinfo"}));
    CHECK(isPages(t.inspector, {"biography"}));
    CHECK((t.leftOut == Names{"jl_fileinfo"}));
}

static void testInspectorLineEntries() {
    const ShellSettings s = withPreset(Preset::LayoutLine);
    // M6, a line's entry: it stays, marked missing (a placeholder page).
    const ShellPlan p = makePlan(s, parseLayoutParams({{"inspector", "biography,jl_fileinfo"}}),
                                 resolverMissing({"jl_fileinfo"}));
    CHECK(isPages(p.inspector, {"biography", "jl_fileinfo"}, {"jl_fileinfo"}));
    CHECK(p.inspectorShown);
    CHECK(p.leftOut.empty());
    // Every entry missing: placeholders still, and the side keeps its drawer.
    const ShellPlan q = makePlan(s, parseLayoutParams({{"inspector", "foo,bar"}}), resolverMissing({"foo", "bar"}));
    CHECK(isPages(q.inspector, {"foo", "bar"}, {"foo", "bar"}));
    CHECK((q.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK(q.leftOut.empty());

    // A single value stays one page; the order is the line's.
    CHECK(isPages(makePlan(s, parseLayoutParams({{"inspector", "jl_fileinfo"}}), resolverMissing()).inspector,
                  {"jl_fileinfo"}));
    CHECK(isPages(makePlan(s, parseLayoutParams({{"inspector", "biography"}}), resolverMissing()).inspector,
                  {"biography"}));
    CHECK(isPages(makePlan(s, parseLayoutParams({{"inspector", "jl_fileinfo, biography"}}), resolverMissing()).inspector,
                  {"jl_fileinfo", "biography"}));
    CHECK(isPages(makePlan(s, parseLayoutParams({{"inspector", "biography,none,,queue_manager"}}), resolverMissing())
                      .inspector,
                  {"biography", "queue_manager"}));

    // "" and none: no inspector and no drawer; the default doesn't come back.
    for (const char* value : {"", "none", " None ", ",", "none,none"}) {
        const ShellPlan r = makePlan(s, parseLayoutParams({{"inspector", value}}), resolverMissing());
        CHECK(r.inspector.empty() && !r.inspectorShown && r.inspectorDrawer.empty());
        CHECK(r.leftOut.empty());
    }
}

static void testInspectorOneOfEach() {
    const ShellSettings s = withPreset(Preset::LayoutLine);
    // A name repeated: the repeat is left out, the first keeps its place.
    const ShellPlan p = makePlan(s, parseLayoutParams({{"inspector", "biography,jl_fileinfo,biography"}}),
                                 resolverMissing());
    CHECK(isPages(p.inspector, kInspectorDefault));
    CHECK((p.leftOut == Names{"biography"}));
    // A repeated placeholder too (compared as itself).
    const ShellPlan q = makePlan(s, parseLayoutParams({{"inspector", "foo,biography,foo"}}), resolverMissing({"foo"}));
    CHECK(isPages(q.inspector, {"foo", "biography"}, {"foo"}));
    CHECK((q.leftOut == Names{"foo"}));
    // Compared by what a name instantiates: an alias of an earlier page is a repeat.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"inspector", "queue_manager,biography,Queue Manager"}}),
                                 resolverMissing(), aliasIdentity());
    CHECK(isPages(r.inspector, {"queue_manager", "biography"}));
    CHECK((r.leftOut == Names{"Queue Manager", "queue_manager"}));  // the sidebar drawer's Queue tab, shown here
    CHECK((r.sidebarDrawer == Names{"albumlist"}));
    // Without an identity the two names are two elements.
    CHECK(isPages(makePlan(s, parseLayoutParams({{"inspector", "queue_manager,Queue Manager"}}), resolverMissing())
                      .inspector,
                  {"queue_manager", "Queue Manager"}));

    // Every inspector page counts as shown for the drawers, not only the first.
    const ShellPlan t = makePlan(s, parseLayoutParams({{"inspector", "biography,lastfm_scrobbler"}}), resolverMissing());
    CHECK((t.inspectorDrawer == Names{"tidal-browser", "cloud_browser"}));
    CHECK((t.leftOut == Names{"lastfm_scrobbler"}));
    const ShellPlan u = makePlan(s, parseLayoutParams({{"inspector_drawer", "jl_fileinfo,cloud_browser"}}), resolverMissing());
    CHECK(isPages(u.inspector, kInspectorDefault));
    CHECK((u.inspectorDrawer == Names{"cloud_browser"}));
    CHECK((u.leftOut == Names{"jl_fileinfo"}));
    // With File Info left out, Biography alone is still shown: a drawer tab naming it is left out.
    const ShellPlan v = makePlan(s, parseLayoutParams({{"inspector_drawer", "biography"}}), resolverMissing({"jl_fileinfo"}));
    CHECK(isPages(v.inspector, {"biography"}));
    CHECK(v.inspectorDrawer.empty());
    CHECK((v.leftOut == Names{"jl_fileinfo", "biography"}));
}

static void testInspectorListInTabsMode() {
    // Tabs mode reads inspector= as it reads pages=: a page per name, a
    // placeholder for one that doesn't resolve, and no default.
    const ShellPlan p = makePlan(ShellSettings(), parseLayoutParams({{"mode", "tabs"}, {"inspector", "biography,jl_fileinfo"}}),
                                 resolverMissing({"jl_fileinfo"}));
    CHECK(isPages(p.inspector, {"biography", "jl_fileinfo"}, {"jl_fileinfo"}));
    CHECK(p.inspectorShown);
    CHECK(p.leftOut.empty());
    CHECK(p.inspectorDrawer.empty());
    CHECK(makePlan(ShellSettings(), parseLayoutParams({{"mode", "tabs"}}), resolverMissing()).inspector.empty());
    CHECK(makePlan(ShellSettings(), parseLayoutParams({{"mode", "tabs"}, {"inspector", "none"}}), resolverMissing())
              .inspector.empty());
}

static void testInspectorDiff() {
    const auto all = resolverMissing();
    const LayoutParams none = parseLayoutParams({});
    const ShellPlan base = makePlan(withPreset(Preset::LayoutLine), none, all);
    // The line naming the default list: nothing to rebuild.
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine),
                              parseLayoutParams({{"inspector", "biography,jl_fileinfo"}}), all)) == 0);
    // One page fewer, another order or another page: the inspector is rebuilt.
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"inspector", "biography"}}), all)) ==
          InspectorElement);
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine),
                              parseLayoutParams({{"inspector", "jl_fileinfo,biography"}}), all)) == InspectorElement);
    // From a preset with File Info missing to the line that types it: the
    // placeholder page is a change too.
    const auto noFileInfo = resolverMissing({"jl_fileinfo"});
    const ShellPlan withoutFileInfo = makePlan(ShellSettings(), none, noFileInfo);
    CHECK(diff(withoutFileInfo, makePlan(withPreset(Preset::LayoutLine),
                                         parseLayoutParams({{"inspector", "biography,jl_fileinfo"}}), noFileInfo)) ==
          InspectorElement);
    // No inspector: its drawer goes with it.
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"inspector", "none"}}), all)) ==
          (InspectorShown | InspectorElement | InspectorDrawer));
}

// --- the Browser page (SimPlaylist 2.1's jl_search; unified search item 13) -

static void testSearchPageChoice() {
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop}) {
        const ShellSettings s = withChoices(preset, "plorg", kSearchPageElement);
        // SimPlaylist stays the first page, so the shell still opens on it.
        const ShellPlan p = makePlan(s, parseLayoutParams({}), resolverMissing());
        CHECK((elements(p.pages) == Names{"simplaylist", "jl_search", "albumart_ext"}));
        CHECK(p.titles.empty());
        CHECK(p.leftOut.empty());
        // Without SimPlaylist 2.1: the Browser page left out, the Playlist page kept.
        const ShellPlan q = makePlan(s, parseLayoutParams({}), resolverMissing({"jl_search"}));
        CHECK((elements(q.pages) == Names{"simplaylist", "albumart_ext"}));
        CHECK((q.leftOut == Names{"jl_search"}));
    }

    // From the layout line: a line's pages= wins, titles as written.
    const ShellSettings l = withChoices(Preset::LayoutLine, "plorg", kSearchPageElement);
    const ShellPlan r = makePlan(l, parseLayoutParams({{"pages", "simplaylist,albumart_ext"}, {"titles", "List,Art"}}),
                                 resolverMissing());
    CHECK((elements(r.pages) == Names{"simplaylist", "albumart_ext"}));
    CHECK((r.titles == Names{"List", "Art"}));
    // Without pages= the choice fills in, and titles= stays with the pages it
    // was written for: Browser gets an empty title, its built-in label.
    const ShellPlan t = makePlan(l, parseLayoutParams({{"titles", "List,Art"}}), resolverMissing());
    CHECK((elements(t.pages) == Names{"simplaylist", "jl_search", "albumart_ext"}));
    CHECK((t.titles == Names{"List", "", "Art"}));
    const ShellPlan t1 = makePlan(l, parseLayoutParams({{"titles", "List"}}), resolverMissing());
    CHECK((t1.titles == Names{"List"}));
    // The Browser page left out: no empty title.
    const ShellPlan u = makePlan(l, parseLayoutParams({{"titles", "List,Art"}}), resolverMissing({"jl_search"}));
    CHECK((elements(u.pages) == Names{"simplaylist", "albumart_ext"}));
    CHECK((u.titles == Names{"List", "Art"}));

    // Tabs mode: the same order; a Browser page that doesn't resolve is a
    // placeholder, as any tabs page; titles= stays with its pages there too.
    const ShellPlan v = makePlan(withChoices(Preset::BarBottom, "plorg", kSearchPageElement),
                                 parseLayoutParams({{"mode", "tabs"}, {"titles", "List,Art,Spec"}}),
                                 resolverMissing({"jl_search"}));
    CHECK(v.tabs);
    CHECK((elements(v.pages) == Names{"simplaylist", "jl_search", "albumart_ext", "spectrum"}));
    CHECK(v.pages.size() == 4 && !v.pages[0].placeholder && v.pages[1].placeholder);
    CHECK((v.titles == Names{"List", "", "Art", "Spec"}));
    const ShellPlan w = makePlan(withChoices(Preset::BarBottom, "plorg", kSearchPageElement),
                                 parseLayoutParams({{"mode", "tabs"}, {"pages", "simplaylist,spectrum"}}),
                                 resolverMissing());
    CHECK((elements(w.pages) == Names{"simplaylist", "spectrum"}));
}

static void testPlaylistChoicesOneInstanceEach() {
    ShellSettings s = withChoices(Preset::LayoutLine, "playlist-picker", "playlist");

    // The chosen sidebar element and the chosen Playlist page are shown, so a
    // drawer that lists them leaves them out.
    const LayoutParams line = parseLayoutParams({{"sidebar_drawer", "playlist-picker,queue_manager"},
                                                 {"inspector_drawer", "playlist,cloud_browser"}});
    const ShellPlan p = makePlan(s, line, resolverMissing());
    CHECK(isRegion(p.sidebar, "playlist-picker"));
    CHECK((p.sidebarDrawer == Names{"queue_manager"}));
    CHECK((p.inspectorDrawer == Names{"cloud_browser"}));
    CHECK((p.leftOut == Names{"playlist-picker", "playlist"}));

    // Compared by identity: an alias of either counts as shown.
    const LayoutParams aliases = parseLayoutParams({{"sidebar_drawer", "playlist-list-alias,queue_manager"},
                                                    {"inspector_drawer", "playlist-view-alias,cloud_browser"}});
    const ShellPlan q = makePlan(s, aliases, resolverMissing(), coreAliasIdentity());
    CHECK((q.sidebarDrawer == Names{"queue_manager"}));
    CHECK((q.inspectorDrawer == Names{"cloud_browser"}));
    CHECK((q.leftOut == Names{"playlist-list-alias", "playlist-view-alias"}));

    // Choosing the playlist list frees Playlist Organizer for a drawer tab.
    const ShellPlan r = makePlan(s, parseLayoutParams({{"sidebar_drawer", "plorg,queue_manager"}}), resolverMissing(),
                                 coreAliasIdentity());
    CHECK((r.sidebarDrawer == Names{"plorg", "queue_manager"}));
    CHECK(r.leftOut.empty());
    // With the default choice it stays out, as before.
    const ShellPlan t = makePlan(withPreset(Preset::LayoutLine), parseLayoutParams({{"sidebar_drawer", "plorg,queue_manager"}}),
                                 resolverMissing(), coreAliasIdentity());
    CHECK((t.sidebarDrawer == Names{"queue_manager"}));
    CHECK((t.leftOut == Names{"plorg"}));

    // A line that names its own sidebar and pages: the choices aren't shown,
    // so a drawer may list them.
    const ShellPlan u = makePlan(s, parseLayoutParams({{"sidebar", "plorg"}, {"pages", "simplaylist"},
                                                       {"sidebar_drawer", "playlist-picker"},
                                                       {"inspector_drawer", "playlist"}}),
                                 resolverMissing(), coreAliasIdentity());
    CHECK((u.sidebarDrawer == Names{"playlist-picker"}));
    CHECK((u.inspectorDrawer == Names{"playlist"}));
    CHECK(u.leftOut.empty());

    // The stored drawer lists hold only drawer candidates, so under a preset
    // the choices never remove a stored tab.
    s.preset = Preset::BarBottom;
    const ShellPlan v = makePlan(s, parseLayoutParams({}), resolverMissing(), coreAliasIdentity());
    CHECK((v.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((v.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
}

static void testPlaylistChoicesDiff() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        const ShellPlan base = makePlan(withPreset(preset), none, all);
        // The sidebar choice rebuilds the side (its drawer list is unchanged);
        // the playlist choice rebuilds the pages.
        CHECK(diff(base, makePlan(withChoices(preset, "playlist-picker", "simplaylist"), none, all)) == SidebarElement);
        CHECK(diff(base, makePlan(withChoices(preset, "plorg", "playlist"), none, all)) == Pages);
        CHECK(diff(base, makePlan(withChoices(preset, "playlist-picker", "playlist"), none, all)) ==
              (SidebarElement | Pages));
        // And back.
        CHECK(diff(makePlan(withChoices(preset, "playlist-picker", "playlist"), none, all), base) ==
              (SidebarElement | Pages));
    }
    // A hidden sidebar still changes its element (rebuilt, still hidden).
    ShellSettings hidden;
    hidden.sidebar = false;
    ShellSettings hiddenPicker = hidden;
    hiddenPicker.sidebarElement = "playlist-picker";
    CHECK(diff(makePlan(hidden, none, all), makePlan(hiddenPicker, none, all)) == SidebarElement);

    // Under "From the layout line", where the line names both, the choices change nothing.
    const LayoutParams both = parseLayoutParams({{"sidebar", "plorg"}, {"pages", "simplaylist,albumart_ext"}});
    CHECK(diff(makePlan(withPreset(Preset::LayoutLine), both, all),
               makePlan(withChoices(Preset::LayoutLine, "playlist-picker", "playlist"), both, all)) == 0);

    // Tabs mode: the playlist choice rebuilds the pages, the sidebar choice nothing.
    const LayoutParams tabs = parseLayoutParams({{"mode", "tabs"}});
    const ShellPlan tabsBase = makePlan(ShellSettings(), tabs, all);
    CHECK(diff(tabsBase, makePlan(withChoices(Preset::BarBottom, "plorg", "playlist"), tabs, all)) == Pages);
    CHECK(diff(tabsBase, makePlan(withChoices(Preset::BarBottom, "playlist-picker", "simplaylist"), tabs, all)) == 0);
    const LayoutParams tabsPages = parseLayoutParams({{"mode", "tabs"}, {"pages", "albumart_ext"}});
    CHECK(diff(makePlan(ShellSettings(), tabsPages, all),
               makePlan(withChoices(Preset::BarBottom, "plorg", "playlist"), tabsPages, all)) == 0);
}

// --- controls place (P13b, D400-D401) ---------------------------------------

static ShellSettings waveTopWith(ControlsPlace place) {
    ShellSettings s = withPreset(Preset::WaveTop);
    s.controlsPlace = place;
    return s;
}

static void testControlsPlaceUnderWaveTop() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    const struct {
        ControlsPlace place;
        Column column;
    } cases[] = {
        {ControlsPlace::Bar, Column::None},
        {ControlsPlace::Sidebar, Column::Sidebar},
        {ControlsPlace::Middle, Column::Middle},
        {ControlsPlace::Inspector, Column::Inspector},
    };
    for (const auto& c : cases) {
        const ShellPlan p = makePlan(waveTopWith(c.place), none, all);
        CHECK(isRegion(p.controls, "playback_controls"));
        CHECK(p.controlsColumn == c.column);
        CHECK(p.controlsEdge == (c.column == Column::None ? Edge::Bottom : Edge::None));
        // The waveform stays in the top band wherever the controls are.
        CHECK(isRegion(p.seekbar, "waveform-seekbar") && p.seekbarEdge == Edge::Top);
        // Nothing else moves.
        CHECK(p.sidebarShown && p.inspectorShown);
        CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext"}));
        CHECK((p.pane == Names{"spectrum", "vectorscope"}));
    }
}

static void testControlsFallBackToTheBar() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    // A hidden side: the bar (D401).
    ShellSettings s = waveTopWith(ControlsPlace::Sidebar);
    s.sidebar = false;
    ShellPlan p = makePlan(s, none, all);
    CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
    s = waveTopWith(ControlsPlace::Inspector);
    s.inspector = false;
    p = makePlan(s, none, all);
    CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
    // A side whose element isn't installed has no column either.
    p = makePlan(waveTopWith(ControlsPlace::Sidebar), none, resolverMissing({"plorg"}));
    CHECK(!p.sidebar && p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
    p = makePlan(waveTopWith(ControlsPlace::Inspector), none, resolverMissing({"biography", "jl_fileinfo"}));
    CHECK(p.inspector.empty() && p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
    // One of its pages installed is enough.
    p = makePlan(waveTopWith(ControlsPlace::Inspector), none, resolverMissing({"biography"}));
    CHECK(isPages(p.inspector, {"jl_fileinfo"}) && p.controlsColumn == Column::Inspector);
    // The other side hidden doesn't matter.
    s = waveTopWith(ControlsPlace::Sidebar);
    s.inspector = false;
    CHECK(makePlan(s, none, all).controlsColumn == Column::Sidebar);
    // The middle column always holds them, with both sides hidden too.
    s = waveTopWith(ControlsPlace::Middle);
    s.sidebar = false;
    s.inspector = false;
    p = makePlan(s, none, all);
    CHECK(p.controlsColumn == Column::Middle && p.controlsEdge == Edge::None);
    p = makePlan(waveTopWith(ControlsPlace::Middle), none, resolverMissing({"plorg", "biography", "jl_fileinfo"}));
    CHECK(p.controlsColumn == Column::Middle);
}

static void testControlsPlaceIgnoredElsewhere() {
    const auto all = resolverMissing();
    for (ControlsPlace place : {ControlsPlace::Sidebar, ControlsPlace::Middle, ControlsPlace::Inspector}) {
        ShellSettings s;
        s.controlsPlace = place;
        // Player bar at the bottom: the waveform and the controls share the bar.
        s.preset = Preset::BarBottom;
        ShellPlan p = makePlan(s, parseLayoutParams({}), all);
        CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom && p.seekbarEdge == Edge::Bottom);
        // From the layout line.
        s.preset = Preset::LayoutLine;
        p = makePlan(s, parseLayoutParams({}), all);
        CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
        p = makePlan(s, parseLayoutParams({{"controls", "playback_controls"}}), all);
        CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
        // Tabs mode.
        s.preset = Preset::WaveTop;
        p = makePlan(s, parseLayoutParams({{"mode", "tabs"}, {"controls", "playback_controls"}}), all);
        CHECK(p.controlsColumn == Column::None && p.controlsEdge == Edge::Bottom);
        p = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), all);
        CHECK(!p.controls && p.controlsColumn == Column::None && p.controlsEdge == Edge::None);
    }
}

static void testControlsAbsentGivesNoPlace() {
    for (ControlsPlace place : {ControlsPlace::Bar, ControlsPlace::Sidebar, ControlsPlace::Middle, ControlsPlace::Inspector}) {
        const ShellPlan p = makePlan(waveTopWith(place), parseLayoutParams({}), resolverMissing({"playback_controls"}));
        CHECK(!p.controls && p.controlsEdge == Edge::None && p.controlsColumn == Column::None);
    }
}

static void testControlsInvariant() {
    // The controls are present exactly when one of controlsEdge and
    // controlsColumn is set, never both, over every combination.
    int combinations = 0;
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        for (ControlsPlace place : {ControlsPlace::Bar, ControlsPlace::Sidebar, ControlsPlace::Middle, ControlsPlace::Inspector}) {
            for (int sides = 0; sides < 4; ++sides) {
                for (int missing = 0; missing < 8; ++missing) {
                    for (bool tabs : {false, true}) {
                        ShellSettings s;
                        s.preset = preset;
                        s.controlsPlace = place;
                        s.sidebar = (sides & 1) != 0;
                        s.inspector = (sides & 2) != 0;
                        std::set<std::string> gone;
                        if (missing & 1) gone.insert("playback_controls");
                        if (missing & 2) gone.insert("plorg");
                        if (missing & 4) gone.insert("biography");
                        const LayoutParams params = tabs ? parseLayoutParams({{"mode", "tabs"}, {"controls", "playback_controls"}})
                                                         : parseLayoutParams({});
                        const ShellPlan p = makePlan(s, params, resolverMissing(gone));
                        const bool edge = p.controlsEdge != Edge::None;
                        const bool column = p.controlsColumn != Column::None;
                        CHECK(p.controls.has_value() == (edge || column));
                        CHECK(!(edge && column));
                        CHECK(p.controlsEdge == Edge::None || p.controlsEdge == Edge::Bottom);
                        // A column only under Waveform on top in window mode, a side only while shown.
                        if (column) CHECK(preset == Preset::WaveTop && !tabs);
                        if (p.controlsColumn == Column::Sidebar) CHECK(p.sidebarShown);
                        if (p.controlsColumn == Column::Inspector) CHECK(p.inspectorShown);
                        ++combinations;
                    }
                }
            }
        }
    }
    CHECK(combinations == 3 * 4 * 4 * 8 * 2);
}

static void testControlsDiff() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    const ShellPlan bar = makePlan(waveTopWith(ControlsPlace::Bar), none, all);
    const ShellPlan sidebar = makePlan(waveTopWith(ControlsPlace::Sidebar), none, all);
    const ShellPlan middle = makePlan(waveTopWith(ControlsPlace::Middle), none, all);
    const ShellPlan inspector = makePlan(waveTopWith(ControlsPlace::Inspector), none, all);
    // To or from the bar: the bar's contents change too.
    CHECK(diff(bar, sidebar) == (Band | Controls));
    CHECK(diff(inspector, bar) == (Band | Controls));
    // Between columns: only the footer moves.
    CHECK(diff(sidebar, middle) == Controls);
    CHECK(diff(middle, inspector) == Controls);
    CHECK(diff(inspector, sidebar) == Controls);
    CHECK(diff(middle, middle) == 0);
    // Moving the controls leaves the top band's contents unchanged, so the
    // waveform band is not rebuilt (UI: only changed edges are).
    for (const ShellPlan* p : {&sidebar, &middle, &inspector}) {
        CHECK(p->seekbar == bar.seekbar && p->seekbarEdge == bar.seekbarEdge);
    }
    // Hiding the side that holds them: the side, the footer and the bar.
    ShellSettings hidden = waveTopWith(ControlsPlace::Sidebar);
    hidden.sidebar = false;
    CHECK(diff(sidebar, makePlan(hidden, none, all)) == (SidebarShown | Band | Controls));
    CHECK(diff(makePlan(hidden, none, all), sidebar) == (SidebarShown | Band | Controls));
    // Hiding the other side moves nothing.
    ShellSettings other = waveTopWith(ControlsPlace::Sidebar);
    other.inspector = false;
    CHECK(diff(sidebar, makePlan(other, none, all)) == InspectorShown);
    // A stored place changes nothing under the other presets.
    ShellSettings bottomSidebar = withPreset(Preset::BarBottom);
    bottomSidebar.controlsPlace = ControlsPlace::Sidebar;
    CHECK(diff(makePlan(withPreset(Preset::BarBottom), none, all), makePlan(bottomSidebar, none, all)) == 0);
    ShellSettings lineMiddle = withPreset(Preset::LayoutLine);
    lineMiddle.controlsPlace = ControlsPlace::Middle;
    CHECK(diff(makePlan(withPreset(Preset::LayoutLine), none, all), makePlan(lineMiddle, none, all)) == 0);
    // A preset switch with a stored column: the bands and the footer.
    CHECK(diff(makePlan(bottomSidebar, none, all), sidebar) == (Band | Controls));
    CHECK(diff(sidebar, makePlan(bottomSidebar, none, all)) == (Band | Controls));
    CHECK(describeChanges(diff(bar, sidebar)) == "band,controls");
    CHECK(describeChanges(diff(sidebar, middle)) == "controls");
}

static void testFooterKept() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    const ShellPlan bar = makePlan(waveTopWith(ControlsPlace::Bar), none, all);
    const ShellPlan sidebar = makePlan(waveTopWith(ControlsPlace::Sidebar), none, all);
    const ShellPlan middle = makePlan(waveTopWith(ControlsPlace::Middle), none, all);
    const auto kept = [](const ShellPlan& built, const ShellPlan& target) {
        return footerKept(built, target, diff(built, target));
    };
    // The sidebar chosen in Preferences while it holds the controls: neither
    // Band nor Controls, but the side is rebuilt, so the footer leaves and
    // goes on the new side. Back again too.
    ShellSettings picker = waveTopWith(ControlsPlace::Sidebar);
    picker.sidebarElement = "playlist-picker";
    const ShellPlan pickerPlan = makePlan(picker, none, all);
    CHECK(pickerPlan.controlsColumn == Column::Sidebar);
    CHECK((diff(sidebar, pickerPlan) & (Band | Controls)) == 0);
    CHECK(!kept(sidebar, pickerPlan));
    CHECK(!kept(pickerPlan, sidebar));
    // The same choice with the footer in the middle or the inspector: kept.
    for (ControlsPlace place : {ControlsPlace::Middle, ControlsPlace::Inspector}) {
        ShellSettings s = waveTopWith(place);
        const ShellPlan before = makePlan(s, none, all);
        s.sidebarElement = "playlist-picker";
        CHECK(kept(before, makePlan(s, none, all)));
    }
    // An inspector rebuilt while it holds them (a hand-made plan: no setting
    // changes the inspector's element under Waveform on top).
    const ShellPlan inspector = makePlan(waveTopWith(ControlsPlace::Inspector), none, all);
    ShellPlan otherInspector = inspector;
    otherInspector.inspector = {Region{"lyrics"}};
    CHECK(!kept(inspector, otherInspector));
    // What leaves the holding side alone keeps it: the other side, the
    // drawers, the pane mode, the look.
    ShellSettings s = waveTopWith(ControlsPlace::Sidebar);
    s.inspector = false;
    CHECK(kept(sidebar, makePlan(s, none, all)));
    s = waveTopWith(ControlsPlace::Sidebar);
    s.sidebarDrawer = {"queue_manager"};
    s.paneMode = PaneMode::Spectrogram;
    s.look = Look::Solid;
    CHECK(kept(sidebar, makePlan(s, none, all)));
    // A move or the bar: not kept (Band or Controls attach it).
    CHECK(!kept(sidebar, middle));
    CHECK(!kept(bar, sidebar));
    CHECK(!kept(sidebar, bar));
    // No footer on either side: nothing to keep or attach.
    CHECK(kept(bar, bar));

    // Over every pair of settings: a footer not kept without Band or Controls
    // (the step that attaches it is skipped then) always has a shown side to
    // go on, the one rebuilt for another element; a kept footer's column is
    // the one it was in.
    int pairs = 0, rebuilt = 0;
    std::vector<ShellSettings> settings;
    for (Preset preset : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        for (ControlsPlace place : {ControlsPlace::Bar, ControlsPlace::Sidebar, ControlsPlace::Middle, ControlsPlace::Inspector}) {
            for (int sides = 0; sides < 4; ++sides) {
                for (const ElementChoice& choice : sidebarElementChoices()) {
                    ShellSettings one;
                    one.preset = preset;
                    one.controlsPlace = place;
                    one.sidebar = (sides & 1) != 0;
                    one.inspector = (sides & 2) != 0;
                    one.sidebarElement = choice.element;
                    settings.push_back(one);
                }
            }
        }
    }
    for (const ShellSettings& from : settings) {
        const ShellPlan built = makePlan(from, none, all);
        for (const ShellSettings& to : settings) {
            const ShellPlan target = makePlan(to, none, all);
            const unsigned changes = diff(built, target);
            if (footerKept(built, target, changes)) {
                CHECK(target.controlsColumn == built.controlsColumn);
            } else if (!(changes & (Band | Controls))) {
                CHECK((target.controlsColumn == Column::Sidebar && (changes & SidebarElement) && target.sidebar &&
                       target.sidebarShown) ||
                      (target.controlsColumn == Column::Inspector && (changes & InspectorElement) && !target.inspector.empty() &&
                       target.inspectorShown));
                ++rebuilt;
            }
            ++pairs;
        }
    }
    CHECK(pairs == 96 * 96);
    CHECK(rebuilt > 0);  // the sidebar choice under Waveform on top is among the pairs
}

static void testColumnName() {
    CHECK(std::strcmp(columnName(Column::Sidebar), "sidebar") == 0);
    CHECK(std::strcmp(columnName(Column::Middle), "middle") == 0);
    CHECK(std::strcmp(columnName(Column::Inspector), "inspector") == 0);
    CHECK(std::strcmp(columnName(Column::None), "") == 0);
}

// --- diff ------------------------------------------------------------------

static void testDiffFromSettings() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    const ShellPlan base = makePlan(ShellSettings(), none, all);

    CHECK(diff(base, base) == 0);

    ShellSettings glass;
    glass.look = Look::Glass;
    CHECK(diff(base, makePlan(glass, none, all)) == Restyle);

    // The look variants restyle, each alone, in Refined and Glass.
    ShellSettings large;
    large.corners = Corners::Large;
    CHECK(diff(base, makePlan(large, none, all)) == Restyle);
    ShellSettings clear;
    clear.glass = GlassStyle::Clear;
    CHECK(diff(base, makePlan(clear, none, all)) == Restyle);
    ShellSettings glassClear = glass;
    glassClear.glass = GlassStyle::Clear;
    CHECK(diff(makePlan(glass, none, all), makePlan(glassClear, none, all)) == Restyle);
    // Tabs mode reads no Preferences but the Playlist page's element, so the
    // variants change nothing there.
    const LayoutParams tabs = parseLayoutParams({{"mode", "tabs"}});
    ShellSettings variants;
    variants.corners = Corners::Large;
    variants.glass = GlassStyle::Clear;
    CHECK(diff(makePlan(ShellSettings(), tabs, all), makePlan(variants, tabs, all)) == 0);

    CHECK(diff(base, makePlan(withPreset(Preset::WaveTop), none, all)) == Band);
    CHECK(diff(makePlan(withPreset(Preset::WaveTop), none, all), base) == Band);

    ShellSettings noSidebar;
    noSidebar.sidebar = false;
    CHECK(diff(base, makePlan(noSidebar, none, all)) == SidebarShown);

    ShellSettings noInspector;
    noInspector.inspector = false;
    CHECK(diff(base, makePlan(noInspector, none, all)) == InspectorShown);

    ShellSettings vis;
    vis.vis = {"spectrum"};
    CHECK(diff(base, makePlan(vis, none, all)) == Pane);

    // Pane modes: (b) changes the pane, (c) only the overlay and the mode.
    ShellSettings modeB;
    modeB.paneMode = PaneMode::Spectrogram;
    CHECK(diff(base, makePlan(modeB, none, all)) == Pane);
    ShellSettings modeC;
    modeC.paneMode = PaneMode::SpectrogramOverPages;
    CHECK(diff(base, makePlan(modeC, none, all)) == Pane);
    CHECK(diff(makePlan(modeB, none, all), makePlan(modeC, none, all)) == Pane);
    // A stored Spectrogram mode without Spectrogram is the same plan as (a).
    const auto noSpectrogram = resolverMissing({"spectrogram"});
    CHECK(diff(makePlan(ShellSettings(), none, noSpectrogram), makePlan(modeB, none, noSpectrogram)) == 0);
    // Unchecking Vectorscope in (b): the pane stays, the kept list changes.
    ShellSettings modeBScope = modeB;
    modeBScope.vis = {"spectrum"};
    const ShellPlan b = makePlan(modeB, none, all);
    const ShellPlan bScope = makePlan(modeBScope, none, all);
    CHECK(b.pane == bScope.pane && b.paneKeep != bScope.paneKeep);
    CHECK(diff(b, bScope) == Pane);

    ShellSettings bleed;
    bleed.titlebar = Titlebar::Standard;
    CHECK(diff(base, makePlan(bleed, none, all)) == Chrome);
    ShellSettings compact;
    compact.titlebar = Titlebar::Compact;
    CHECK(diff(base, makePlan(compact, none, all)) == Chrome);
    CHECK(diff(makePlan(bleed, none, all), makePlan(compact, none, all)) == Chrome);

    // Preset -> layout line with the same names: nothing to rebuild, but only
    // from bar_bottom with both side checkboxes on and every default resolving.
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine), none, all)) == 0);
    CHECK(diff(makePlan(withPreset(Preset::WaveTop), none, all), makePlan(withPreset(Preset::LayoutLine), none, all)) ==
          Band);
    ShellSettings hidden = noSidebar;
    ShellSettings hiddenLine = noSidebar;
    hiddenLine.preset = Preset::LayoutLine;
    CHECK(diff(makePlan(hidden, none, all), makePlan(hiddenLine, none, all)) == SidebarShown);

    // A line that names other elements makes them change only under "From the layout line".
    const LayoutParams other = parseLayoutParams({{"sidebar", "queue_manager"}, {"pages", "simplaylist"}});
    CHECK(diff(base, makePlan(ShellSettings(), other, all)) == 0);
    // The new sidebar element also leaves the sidebar drawer (one instance each).
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine), other, all)) == (SidebarElement | Pages | SidebarDrawer));

    // Preferences' drawer lists.
    ShellSettings drawers;
    drawers.sidebarDrawer = {"albumlist"};
    CHECK(diff(base, makePlan(drawers, none, all)) == SidebarDrawer);
    drawers = ShellSettings();
    drawers.inspectorDrawer = {"cloud_browser", "lastfm_scrobbler"};
    CHECK(diff(base, makePlan(drawers, none, all)) == InspectorDrawer);
    // A hidden side keeps its drawer, so hiding it changes only its shown state.
    ShellSettings hiddenSide;
    hiddenSide.inspector = false;
    CHECK(diff(base, makePlan(hiddenSide, none, all)) == InspectorShown);

    // leftOut is diagnostics only.
    ShellPlan noted = base;
    noted.leftOut = {"vectorscope"};
    CHECK(diff(base, noted) == 0);
}

static void testDiffEachFlagAlone() {
    const ShellPlan base = makePlan(ShellSettings(), parseLayoutParams({}), resolverMissing());
    ShellPlan p;

    p = base; p.titlebar = Titlebar::Standard;            CHECK(diff(base, p) == Chrome);
    p = base; p.titlebar = Titlebar::Compact;             CHECK(diff(base, p) == Chrome);
    p = base; p.look = Look::Glass;                       CHECK(diff(base, p) == Restyle);
    p = base; p.corners = Corners::Large;                 CHECK(diff(base, p) == Restyle);
    p = base; p.glass = GlassStyle::Clear;                CHECK(diff(base, p) == Restyle);
    p = base; p.sidebarShown = false;                     CHECK(diff(base, p) == SidebarShown);
    p = base; p.sidebar->element = "queue_manager";       CHECK(diff(base, p) == SidebarElement);
    p = base; p.sidebar->placeholder = true;              CHECK(diff(base, p) == SidebarElement);
    p = base; p.inspectorShown = false;                   CHECK(diff(base, p) == InspectorShown);
    p = base; p.inspector[0].element = "lyrics";          CHECK(diff(base, p) == InspectorElement);
    p = base; p.inspector.pop_back();                     CHECK(diff(base, p) == InspectorElement);
    p = base; std::swap(p.inspector[0], p.inspector[1]);  CHECK(diff(base, p) == InspectorElement);
    p = base; p.inspector[1].placeholder = true;          CHECK(diff(base, p) == InspectorElement);
    p = base; p.pages.pop_back();                         CHECK(diff(base, p) == Pages);
    p = base; p.titles = {"List"};                        CHECK(diff(base, p) == Pages);
    p = base; p.pages[0].placeholder = true;              CHECK(diff(base, p) == Pages);
    p = base; p.controls->element = "other";              CHECK(diff(base, p) == Band);
    p = base; p.seekbar->element = "other";               CHECK(diff(base, p) == Band);
    p = base; p.controlsEdge = Edge::Top;                 CHECK(diff(base, p) == Band);
    p = base; p.seekbarEdge = Edge::Top;                  CHECK(diff(base, p) == Band);
    p = base; p.seekbar.reset(); p.seekbarEdge = Edge::None; CHECK(diff(base, p) == Band);
    p = base; p.pane = {"vectorscope", "spectrum"};       CHECK(diff(base, p) == Pane);
    p = base; p.pane.clear();                             CHECK(diff(base, p) == Pane);
    p = base; p.overlay = "spectrogram";                  CHECK(diff(base, p) == Pane);
    p = base; p.paneMode = PaneMode::SpectrogramOverPages; CHECK(diff(base, p) == Pane);
    p = base; p.paneKeep.pop_back();                      CHECK(diff(base, p) == Pane);
    p = base; p.sidebarDrawer = {"albumlist"};            CHECK(diff(base, p) == SidebarDrawer);
    p = base; p.sidebarDrawer.clear();                    CHECK(diff(base, p) == SidebarDrawer);
    p = base; p.inspectorDrawer = {"cloud_browser"};      CHECK(diff(base, p) == InspectorDrawer);
    p = base; std::swap(p.inspectorDrawer[0], p.inspectorDrawer[1]); CHECK(diff(base, p) == InspectorDrawer);
    p = base; p.controlsColumn = Column::Middle;          CHECK(diff(base, p) == Controls);
    CHECK(SidebarDrawer == 512 && InspectorDrawer == 1024 && Controls == 2048);
}

static void testDescribeChanges() {
    CHECK(describeChanges(0) == "none");
    CHECK(describeChanges(Band) == "band");
    CHECK(describeChanges(Band | Restyle) == "restyle,band");
    CHECK(describeChanges(Chrome | SidebarShown | SidebarElement | InspectorShown | InspectorElement | Pages | Pane) ==
          "chrome,sidebar-shown,sidebar-element,inspector-shown,inspector-element,pages,pane");
    CHECK(describeChanges(InspectorDrawer | SidebarDrawer) == "sidebar-drawer,inspector-drawer");
    CHECK(describeChanges(Chrome | Restyle | SidebarShown | SidebarElement | InspectorShown | InspectorElement |
                          SidebarDrawer | InspectorDrawer | Pages | Band | Controls | Pane) ==
          "chrome,restyle,sidebar-shown,sidebar-element,inspector-shown,inspector-element,sidebar-drawer,"
          "inspector-drawer,pages,band,controls,pane");
    CHECK(describeChanges(Controls) == "controls");
    CHECK(describeChanges(Pane | Controls | Band) == "band,controls,pane");
}

int main() {
    testBarBottomDefaults();
    testWaveTopEdges();
    testLayoutLineEdges();
    testEdgeNoneExactlyWhenAbsent();
    testUnresolvedLeftOutUnderPresets();
    testUnresolvedPlaceholdersUnderLayoutLine();
    testLayoutLineMissingKeysGetDefaults();
    testCheckboxesIgnoredUnderLayoutLine();
    testRegionKeysIgnoredUnderPresets();
    testPreferencesApplyInEveryWindowPreset();
    testMeterFromLine();
    testTabsModeAsIn020();
    testDrawerDefaultsResolve();
    testDrawerNeedsItsSide();
    testDrawerLineKeys();
    testDrawerOneInstanceEach();
    testDrawerOneInstanceByIdentity();
    testPaneModes();
    testPaneModeInEveryWindowPreset();
    testChoiceDefaultsMatchPlanDefaults();
    testPlaylistChoicesUnderPresets();
    testPlaylistChoicesUnderLayoutLine();
    testPlaylistChoicesInTabsMode();
    testInspectorDefaultList();
    testInspectorDefaultEntryMissing();
    testInspectorLineEntries();
    testInspectorOneOfEach();
    testInspectorListInTabsMode();
    testInspectorDiff();
    testSearchPageChoice();
    testPlaylistChoicesOneInstanceEach();
    testPlaylistChoicesDiff();
    testSlotFor();
    testControlsPlaceUnderWaveTop();
    testControlsFallBackToTheBar();
    testControlsPlaceIgnoredElsewhere();
    testControlsAbsentGivesNoPlace();
    testControlsInvariant();
    testControlsDiff();
    testFooterKept();
    testColumnName();
    testDiffFromSettings();
    testDiffEachFlagAlone();
    testDescribeChanges();
    std::printf("ShellPlan: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
