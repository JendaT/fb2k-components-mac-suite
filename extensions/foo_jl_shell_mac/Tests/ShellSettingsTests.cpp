//
//  ShellSettingsTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jlshell::parseSettings and the stored forms.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellSettings.h"

#include <cstdio>
#include <cstring>
#include <string>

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
using Stored = std::map<std::string, std::string>;
using Names = std::vector<std::string>;

static bool sameSettings(const ShellSettings& a, const ShellSettings& b) {
    return a.preset == b.preset && a.look == b.look && a.sidebar == b.sidebar &&
           a.inspector == b.inspector && a.fullBleed == b.fullBleed && a.vis == b.vis &&
           a.sidebarDrawer == b.sidebarDrawer && a.inspectorDrawer == b.inspectorDrawer;
}

static void testDefaults() {
    const ShellSettings s = parseSettings({});
    CHECK(s.preset == Preset::BarBottom);
    CHECK(s.look == Look::Glass);
    CHECK(s.sidebar);
    CHECK(s.inspector);
    CHECK(s.fullBleed);
    CHECK((s.vis == Names{"spectrum", "vectorscope"}));
    CHECK((s.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((s.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
}

static void testKnownValues() {
    CHECK(parseSettings({{keys::kLayoutPreset, "bar_bottom"}}).preset == Preset::BarBottom);
    CHECK(parseSettings({{keys::kLayoutPreset, "wave_top"}}).preset == Preset::WaveTop);
    CHECK(parseSettings({{keys::kLayoutPreset, "layout_line"}}).preset == Preset::LayoutLine);
    CHECK(parseSettings({{keys::kLayoutPreset, " wave_top\t"}}).preset == Preset::WaveTop);
    CHECK(parseSettings({{keys::kAppearance, "solid"}}).look == Look::Solid);
    CHECK(parseSettings({{keys::kAppearance, "glass"}}).look == Look::Glass);
    CHECK(!parseSettings({{keys::kShowSidebar, "0"}}).sidebar);
    CHECK(parseSettings({{keys::kShowSidebar, "1"}}).sidebar);
    CHECK(!parseSettings({{keys::kShowInspector, "0"}}).inspector);
    CHECK(!parseSettings({{keys::kFullBleed, "0"}}).fullBleed);
    // One key never moves another.
    const ShellSettings s = parseSettings({{keys::kShowSidebar, "0"}});
    CHECK(s.inspector && s.fullBleed && s.preset == Preset::BarBottom);
}

static void testUnknownValues() {
    const ShellSettings s = parseSettings({
        {keys::kLayoutPreset, "Wave_Top"},  // values are exact
        {keys::kAppearance, "neon"},
        {keys::kShowSidebar, "2"},
        {keys::kShowInspector, ""},
        {keys::kFullBleed, "yes"},
        {keys::kVisElements, ""},
        {keys::kSidebarDrawer, ""},
        {keys::kInspectorDrawer, " , "},
        {"unrelated", "1"},
    });
    CHECK(sameSettings(s, ShellSettings()));
    CHECK(parseSettings({{keys::kLayoutPreset, ""}}).preset == Preset::BarBottom);
    CHECK(parseSettings({{keys::kShowSidebar, "-1"}}).sidebar);
    CHECK(!parseSettings({{keys::kShowSidebar, "2"}, {keys::kShowInspector, "0"}}).inspector);
}

static void testVisNone() {
    CHECK(parseSettings({{keys::kVisElements, "none"}}).vis.empty());
    CHECK(parseSettings({{keys::kVisElements, " NONE "}}).vis.empty());
    CHECK(visToStored({}) == "none");
}

static void testVisCandidateFilter() {
    CHECK((parseSettings({{keys::kVisElements, "spectrum"}}).vis == Names{"spectrum"}));
    CHECK((parseSettings({{keys::kVisElements, "vectorscope"}}).vis == Names{"vectorscope"}));
    CHECK((parseSettings({{keys::kVisElements, "levelmeter,vectorscope"}}).vis == Names{"vectorscope"}));
    CHECK((parseSettings({{keys::kVisElements, " spectrum , oscilloscope "}}).vis == Names{"spectrum"}));
    // Names match exactly, as layout names do.
    CHECK((parseSettings({{keys::kVisElements, "Spectrum,vectorscope"}}).vis == Names{"vectorscope"}));
    // Candidate order whatever the stored order.
    CHECK((parseSettings({{keys::kVisElements, "vectorscope,spectrum"}}).vis == Names{"spectrum", "vectorscope"}));
    // No candidate at all: unknown value, so the default.
    CHECK((parseSettings({{keys::kVisElements, "levelmeter"}}).vis == Names{"spectrum", "vectorscope"}));
    CHECK((parseSettings({{keys::kVisElements, ",,"}}).vis == Names{"spectrum", "vectorscope"}));
    // A "none" item inside a list is just an unknown name.
    CHECK((parseSettings({{keys::kVisElements, "none,spectrum"}}).vis == Names{"spectrum"}));
}

static void testVisDeduplication() {
    CHECK((parseSettings({{keys::kVisElements, "spectrum,spectrum"}}).vis == Names{"spectrum"}));
    CHECK((parseSettings({{keys::kVisElements, "vectorscope,spectrum,vectorscope"}}).vis ==
           Names{"spectrum", "vectorscope"}));
}

static void testRoundTrip() {
    for (Preset p : {Preset::BarBottom, Preset::WaveTop, Preset::LayoutLine}) {
        CHECK(parseSettings({{keys::kLayoutPreset, presetToStored(p)}}).preset == p);
    }
    for (Look l : {Look::Glass, Look::Solid}) {
        CHECK(parseSettings({{keys::kAppearance, lookToStored(l)}}).look == l);
    }
    for (const Names& vis : {Names{}, Names{"spectrum"}, Names{"vectorscope"}, Names{"spectrum", "vectorscope"}}) {
        CHECK(parseSettings({{keys::kVisElements, visToStored(vis)}}).vis == vis);
    }
    CHECK(visToStored({"spectrum", "vectorscope"}) == "spectrum,vectorscope");

    // A full settings value written the way ShellConfig writes it reads back.
    ShellSettings s;
    s.preset = Preset::WaveTop;
    s.look = Look::Solid;
    s.sidebar = false;
    s.inspector = true;
    s.fullBleed = false;
    s.vis = {"vectorscope"};
    s.sidebarDrawer = {"albumlist"};
    s.inspectorDrawer = {};
    const Stored stored{
        {keys::kLayoutPreset, presetToStored(s.preset)},
        {keys::kAppearance, lookToStored(s.look)},
        {keys::kShowSidebar, s.sidebar ? "1" : "0"},
        {keys::kShowInspector, s.inspector ? "1" : "0"},
        {keys::kFullBleed, s.fullBleed ? "1" : "0"},
        {keys::kVisElements, visToStored(s.vis)},
        {keys::kSidebarDrawer, visToStored(s.sidebarDrawer)},
        {keys::kInspectorDrawer, visToStored(s.inspectorDrawer)},
    };
    CHECK(sameSettings(parseSettings(stored), s));
}

static void testKeyTable() {
    const auto& table = settingKeys();
    CHECK(table.size() == 8);
    int ints = 0;
    for (const SettingKey& key : table) {
        if (key.isInt) ++ints;
        CHECK(std::strchr(key.name, '.') == nullptr);  // the prefix is added once, by ShellConfig
    }
    CHECK(ints == 3);
}

static void testCandidates() {
    const auto& c = visCandidates();
    CHECK(c.size() == 2);
    CHECK(std::strcmp(c[0].element, "spectrum") == 0 && c[0].kind == PaneKind::Flexible);
    CHECK(std::strcmp(c[1].element, "vectorscope") == 0 && c[1].kind == PaneKind::Square);
    CHECK(std::strcmp(c[0].title, "Spectrum") == 0 && std::strcmp(c[1].title, "Vectorscope") == 0);

    CHECK(paneKindOf("spectrum") == PaneKind::Flexible);
    CHECK(paneKindOf("vectorscope") == PaneKind::Square);
    CHECK(paneKindOf("Vectorscope") == PaneKind::Flexible);  // layout names match exactly
    CHECK(paneKindOf("levelmeter") == PaneKind::Flexible);
    CHECK(paneKindOf("") == PaneKind::Flexible);
}

static void testStateKeysAreNotSettings() {
    // The pane's open state and height are state the shell writes itself:
    // not settings, so writing them never posts the notification or reaches
    // parseSettings.
    for (const SettingKey& key : settingKeys()) {
        CHECK(std::strcmp(key.name, keys::kPaneOpen) != 0);
        CHECK(std::strcmp(key.name, keys::kPaneHeight) != 0);
        CHECK(std::strcmp(key.name, keys::kSidebarWidth) != 0);
        CHECK(std::strcmp(key.name, keys::kInspectorWidth) != 0);
        for (const char* state : {keys::kSidebarDrawerOpen, keys::kSidebarDrawerHeight, keys::kSidebarDrawerTab,
                                  keys::kInspectorDrawerOpen, keys::kInspectorDrawerHeight, keys::kInspectorDrawerTab}) {
            CHECK(std::strcmp(key.name, state) != 0);
        }
    }
    CHECK(std::strcmp(keys::kPaneOpen, "pane_open") == 0);
    CHECK(std::strcmp(keys::kPaneHeight, "pane_height") == 0);
    CHECK(std::strcmp(keys::kSidebarDrawerOpen, "sidebar_drawer_open") == 0);
    CHECK(std::strcmp(keys::kSidebarDrawerHeight, "sidebar_drawer_height") == 0);
    CHECK(std::strcmp(keys::kSidebarDrawerTab, "sidebar_drawer_tab") == 0);
    CHECK(std::strcmp(keys::kInspectorDrawerOpen, "inspector_drawer_open") == 0);
    CHECK(std::strcmp(keys::kInspectorDrawerHeight, "inspector_drawer_height") == 0);
    CHECK(std::strcmp(keys::kInspectorDrawerTab, "inspector_drawer_tab") == 0);
}

// --- drawers (P12) ---------------------------------------------------------

static const Names kSidebarDefault{"queue_manager", "albumlist"};
static const Names kInspectorDefault{"lastfm_scrobbler", "tidal-browser", "cloud_browser"};

static void testDrawerKeys() {
    CHECK(std::strcmp(keys::kSidebarDrawer, "sidebar_drawer") == 0);
    CHECK(std::strcmp(keys::kInspectorDrawer, "inspector_drawer") == 0);
    bool sidebar = false, inspector = false;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kSidebarDrawer) == 0) sidebar = !key.isInt;
        if (std::strcmp(key.name, keys::kInspectorDrawer) == 0) inspector = !key.isInt;
    }
    CHECK(sidebar && inspector);  // both settings, stored as strings
}

static void testDrawerCandidates() {
    const auto& c = drawerCandidates();
    CHECK(c.size() == 5);
    const char* const elements[] = {"queue_manager", "albumlist", "lastfm_scrobbler", "tidal-browser", "cloud_browser"};
    const char* const titles[] = {"Queue", "Library", "Last.fm", "Tidal", "Cloud"};
    for (size_t i = 0; i < c.size() && i < 5; ++i) {
        CHECK(std::strcmp(c[i].element, elements[i]) == 0);
        CHECK(std::strcmp(c[i].title, titles[i]) == 0);
        CHECK(std::strcmp(drawerTitle(elements[i]), titles[i]) == 0);
    }
    CHECK(std::strcmp(drawerTitle("plorg"), "") == 0);
    CHECK(std::strcmp(drawerTitle("Queue_Manager"), "") == 0);  // layout names match exactly
    CHECK(std::strcmp(drawerTitle(""), "") == 0);
    CHECK(kDrawerTabsMax == 3);
    CHECK(defaultSidebarDrawer() == kSidebarDefault);
    CHECK(defaultInspectorDrawer() == kInspectorDefault);
}

static void testDrawerParse() {
    const auto sidebar = [](const char* value) { return parseSettings({{keys::kSidebarDrawer, value}}).sidebarDrawer; };
    const auto inspector = [](const char* value) {
        return parseSettings({{keys::kInspectorDrawer, value}}).inspectorDrawer;
    };
    // Absent: the default.
    CHECK(parseSettings({}).sidebarDrawer == kSidebarDefault);
    CHECK(parseSettings({}).inspectorDrawer == kInspectorDefault);
    // "none", any case, trimmed: empty.
    CHECK(sidebar("none").empty());
    CHECK(sidebar(" NONE\t").empty());
    CHECK(inspector("None").empty());
    // The stored order is kept, any candidate in either drawer.
    CHECK((sidebar("albumlist,queue_manager") == Names{"albumlist", "queue_manager"}));
    CHECK((inspector("cloud_browser,lastfm_scrobbler") == Names{"cloud_browser", "lastfm_scrobbler"}));
    CHECK((sidebar("tidal-browser") == Names{"tidal-browser"}));
    // Duplicates are dropped.
    CHECK((sidebar("albumlist,albumlist,queue_manager") == Names{"albumlist", "queue_manager"}));
    // At most three, after filtering and deduplication.
    CHECK((inspector("cloud_browser,tidal-browser,lastfm_scrobbler,queue_manager") ==
           Names{"cloud_browser", "tidal-browser", "lastfm_scrobbler"}));
    CHECK((inspector("plorg,cloud_browser,cloud_browser,tidal-browser,albumlist,queue_manager") ==
           Names{"cloud_browser", "tidal-browser", "albumlist"}));
    // Unknown names and wrong-case names are dropped.
    CHECK((sidebar("plorg,queue_manager,spectrum") == Names{"queue_manager"}));
    CHECK((sidebar("Queue_Manager,albumlist") == Names{"albumlist"}));
    // No candidate left: the default.
    CHECK(sidebar("plorg") == kSidebarDefault);
    CHECK(sidebar("ALBUMLIST") == kSidebarDefault);
    CHECK(sidebar("") == kSidebarDefault);
    CHECK(inspector(",,") == kInspectorDefault);
    // A "none" item inside a list is an unknown name.
    CHECK((sidebar("none,albumlist") == Names{"albumlist"}));
    // Whitespace around items and the value.
    CHECK((sidebar("  albumlist , \tqueue_manager  ") == Names{"albumlist", "queue_manager"}));
    // One key never moves the other.
    const ShellSettings s = parseSettings({{keys::kSidebarDrawer, "none"}});
    CHECK(s.sidebarDrawer.empty() && s.inspectorDrawer == kInspectorDefault);
}

static void testDrawerRoundTrip() {
    for (const Names& list : {Names{}, Names{"albumlist"}, Names{"queue_manager", "albumlist"},
                              Names{"cloud_browser", "queue_manager", "lastfm_scrobbler"}, kInspectorDefault}) {
        CHECK(parseSettings({{keys::kSidebarDrawer, visToStored(list)}}).sidebarDrawer == list);
        CHECK(parseSettings({{keys::kInspectorDrawer, visToStored(list)}}).inspectorDrawer == list);
    }
    CHECK(visToStored(kInspectorDefault) == "lastfm_scrobbler,tidal-browser,cloud_browser");
}

static void testJoinedTitles() {
    CHECK(joinedTitles({}) == "");
    CHECK(joinedTitles({"Queue"}) == "Queue");
    CHECK(joinedTitles({"Queue", "Library"}) == "Queue and Library");
    CHECK(joinedTitles({"Last.fm", "Tidal", "Cloud"}) == "Last.fm, Tidal and Cloud");
    CHECK(joinedTitles({"A", "B", "C", "D"}) == "A, B, C and D");
}

static void testHelpers() {
    CHECK(trimmed("  a b \t") == "a b");
    CHECK(trimmed(" \t ").empty());
    CHECK(equalsIgnoringCase("NoNe", "none"));
    CHECK(!equalsIgnoringCase("non", "none"));
}

int main() {
    testDefaults();
    testKnownValues();
    testUnknownValues();
    testVisNone();
    testVisCandidateFilter();
    testVisDeduplication();
    testRoundTrip();
    testKeyTable();
    testCandidates();
    testStateKeysAreNotSettings();
    testDrawerKeys();
    testDrawerCandidates();
    testDrawerParse();
    testDrawerRoundTrip();
    testJoinedTitles();
    testHelpers();
    std::printf("ShellSettings: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
