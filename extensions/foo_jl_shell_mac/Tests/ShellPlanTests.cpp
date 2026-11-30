//
//  ShellPlanTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jlshell::makePlan and jlshell::diff: the
//  precedence rules of D347/D348 and what a live change rebuilds.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellPlan.h"

#include <cstdio>
#include <cstring>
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

static void testBarBottomDefaults() {
    const ShellPlan p = makePlan(withPreset(Preset::BarBottom), parseLayoutParams({}), resolverMissing());
    CHECK(!p.tabs);
    CHECK(!p.meter);
    CHECK(isRegion(p.sidebar, "plorg"));
    CHECK(isRegion(p.inspector, "biography"));
    CHECK(p.sidebarShown && p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext"}));
    CHECK(p.titles.empty());
    CHECK(isRegion(p.controls, "playback_controls"));
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK(p.controlsEdge == Edge::Bottom);
    CHECK(p.seekbarEdge == Edge::Bottom);
    CHECK((p.pane == Names{"spectrum", "vectorscope"}));
    CHECK(p.look == Look::Glass);
    CHECK(p.fullBleed);
    CHECK((p.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((p.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK(p.leftOut.empty());
}

static void testWaveTopEdges() {
    const ShellPlan p = makePlan(withPreset(Preset::WaveTop), parseLayoutParams({}), resolverMissing());
    CHECK(p.seekbarEdge == Edge::Top);
    CHECK(p.controlsEdge == Edge::Bottom);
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
                                     resolverMissing({"plorg", "albumart_ext", "biography", "vectorscope"}));
        CHECK(!p.sidebar && !p.sidebarShown);
        CHECK(!p.inspector && !p.inspectorShown);
        CHECK((elements(p.pages) == Names{"simplaylist"}));
        CHECK((p.pane == Names{"spectrum"}));
        CHECK((p.leftOut == Names{"plorg", "biography", "albumart_ext", "vectorscope"}));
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
    CHECK(isRegion(p.inspector, "baz", true));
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
                                 resolverMissing({"biography"}));
    CHECK(isRegion(p.sidebar, "plorg"));
    CHECK(!p.inspector && !p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "spectrum"}));
    CHECK((p.titles == Names{"List", "Spec"}));
    CHECK(isRegion(p.controls, "playback_controls"));
    CHECK(isRegion(p.seekbar, "waveform-seekbar"));
    CHECK((p.leftOut == Names{"biography"}));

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
    CHECK(isRegion(q.inspector, "biography") && !q.inspectorShown);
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
        s.fullBleed = false;
        s.vis = {"vectorscope"};
        const ShellPlan p = makePlan(s, parseLayoutParams({{"chrome", "fullbleed"}}), resolverMissing());
        CHECK(p.look == Look::Solid);
        CHECK(!p.fullBleed);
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
    // Settings must not matter in tabs mode.
    ShellSettings s = withPreset(Preset::WaveTop);
    s.look = Look::Solid;
    s.sidebar = false;

    const ShellPlan p = makePlan(s, parseLayoutParams({{"mode", "tabs"}}), resolverMissing({"spectrum"}));
    CHECK(p.tabs);
    CHECK(!p.meter);
    CHECK(!p.sidebar && !p.inspector && !p.controls && !p.seekbar);
    CHECK(!p.sidebarShown && !p.inspectorShown);
    CHECK((elements(p.pages) == Names{"simplaylist", "albumart_ext", "spectrum"}));
    CHECK(p.pages.size() == 3 && p.pages[2].placeholder);  // 0.2.0 showed a placeholder
    CHECK(p.titles.empty());
    CHECK(p.pane.empty());
    CHECK(p.sidebarDrawer.empty() && p.inspectorDrawer.empty());
    CHECK(!p.fullBleed);
    CHECK(p.look == Look::Glass);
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
    CHECK(d.sidebar && d.inspector);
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
    CHECK(!q.inspector && q.inspectorDrawer.empty());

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

static void testSlotFor() {
    CHECK(std::strcmp(slotFor(Edge::Top), "top") == 0);
    CHECK(std::strcmp(slotFor(Edge::Bottom), "bar") == 0);
    CHECK(std::strcmp(slotFor(Edge::None), "") == 0);
}

// --- diff ------------------------------------------------------------------

static void testDiffFromSettings() {
    const LayoutParams none = parseLayoutParams({});
    const auto all = resolverMissing();
    const ShellPlan base = makePlan(ShellSettings(), none, all);

    CHECK(diff(base, base) == 0);

    ShellSettings solid;
    solid.look = Look::Solid;
    CHECK(diff(base, makePlan(solid, none, all)) == Restyle);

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

    ShellSettings bleed;
    bleed.fullBleed = false;
    CHECK(diff(base, makePlan(bleed, none, all)) == Chrome);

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

    p = base; p.fullBleed = !p.fullBleed;                 CHECK(diff(base, p) == Chrome);
    p = base; p.look = Look::Solid;                       CHECK(diff(base, p) == Restyle);
    p = base; p.sidebarShown = false;                     CHECK(diff(base, p) == SidebarShown);
    p = base; p.sidebar->element = "queue_manager";       CHECK(diff(base, p) == SidebarElement);
    p = base; p.sidebar->placeholder = true;              CHECK(diff(base, p) == SidebarElement);
    p = base; p.inspectorShown = false;                   CHECK(diff(base, p) == InspectorShown);
    p = base; p.inspector->element = "lyrics";            CHECK(diff(base, p) == InspectorElement);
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
    p = base; p.sidebarDrawer = {"albumlist"};            CHECK(diff(base, p) == SidebarDrawer);
    p = base; p.sidebarDrawer.clear();                    CHECK(diff(base, p) == SidebarDrawer);
    p = base; p.inspectorDrawer = {"cloud_browser"};      CHECK(diff(base, p) == InspectorDrawer);
    p = base; std::swap(p.inspectorDrawer[0], p.inspectorDrawer[1]); CHECK(diff(base, p) == InspectorDrawer);
    CHECK(SidebarDrawer == 512 && InspectorDrawer == 1024);
}

static void testDescribeChanges() {
    CHECK(describeChanges(0) == "none");
    CHECK(describeChanges(Band) == "band");
    CHECK(describeChanges(Band | Restyle) == "restyle,band");
    CHECK(describeChanges(Chrome | SidebarShown | SidebarElement | InspectorShown | InspectorElement | Pages | Pane) ==
          "chrome,sidebar-shown,sidebar-element,inspector-shown,inspector-element,pages,pane");
    CHECK(describeChanges(InspectorDrawer | SidebarDrawer) == "sidebar-drawer,inspector-drawer");
    CHECK(describeChanges(Chrome | Restyle | SidebarShown | SidebarElement | InspectorShown | InspectorElement |
                          SidebarDrawer | InspectorDrawer | Pages | Band | Pane) ==
          "chrome,restyle,sidebar-shown,sidebar-element,inspector-shown,inspector-element,sidebar-drawer,"
          "inspector-drawer,pages,band,pane");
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
    testSlotFor();
    testDiffFromSettings();
    testDiffEachFlagAlone();
    testDescribeChanges();
    std::printf("ShellPlan: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
