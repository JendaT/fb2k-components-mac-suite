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
    CHECK(diff(base, makePlan(withPreset(Preset::LayoutLine), other, all)) == (SidebarElement | Pages));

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
}

static void testDescribeChanges() {
    CHECK(describeChanges(0) == "none");
    CHECK(describeChanges(Band) == "band");
    CHECK(describeChanges(Band | Restyle) == "restyle,band");
    CHECK(describeChanges(Chrome | SidebarShown | SidebarElement | InspectorShown | InspectorElement | Pages | Pane) ==
          "chrome,sidebar-shown,sidebar-element,inspector-shown,inspector-element,pages,pane");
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
    testSlotFor();
    testDiffFromSettings();
    testDiffEachFlagAlone();
    testDescribeChanges();
    std::printf("ShellPlan: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
