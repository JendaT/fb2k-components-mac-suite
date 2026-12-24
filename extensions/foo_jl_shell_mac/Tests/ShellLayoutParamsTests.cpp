//
//  ShellLayoutParamsTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jlshell::parseLayoutParams.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "../src/Core/ShellLayoutParams.h"

#include <cstdio>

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

static void testEmpty() {
    const LayoutParams p = parseLayoutParams({});
    CHECK(!p.tabs);
    CHECK(!p.meter);
    CHECK(!p.chromeGiven);
    CHECK(!p.sidebar && !p.inspector && !p.controls && !p.seekbar);
    CHECK(!p.pages && !p.titles);
    CHECK(!p.sidebarDrawer && !p.inspectorDrawer);
    CHECK(!hasRegionKeys(p));
}

static void testMode() {
    CHECK(parseLayoutParams({{"mode", "tabs"}}).tabs);
    CHECK(parseLayoutParams({{"mode", " TABS "}}).tabs);
    CHECK(!parseLayoutParams({{"mode", "window"}}).tabs);
    CHECK(!parseLayoutParams({{"mode", "tab"}}).tabs);
    CHECK(!parseLayoutParams({{"mode", ""}}).tabs);
}

static void testMeterDefaultsOff() {
    // Default 0 in both modes (D347); only meter=1 turns it on.
    CHECK(!parseLayoutParams({}).meter);
    CHECK(!parseLayoutParams({{"mode", "tabs"}}).meter);
    CHECK(parseLayoutParams({{"meter", "1"}}).meter);
    CHECK(parseLayoutParams({{"meter", " 1 "}}).meter);
    CHECK(parseLayoutParams({{"mode", "tabs"}, {"meter", "1"}}).meter);
    CHECK(!parseLayoutParams({{"meter", "0"}}).meter);
    CHECK(!parseLayoutParams({{"meter", "yes"}}).meter);
    CHECK(!parseLayoutParams({{"meter", ""}}).meter);
}

static void testChromeGiven() {
    CHECK(parseLayoutParams({{"chrome", "fullbleed"}}).chromeGiven);
    CHECK(parseLayoutParams({{"chrome", "standard"}}).chromeGiven);
    CHECK(parseLayoutParams({{"chrome", ""}}).chromeGiven);
    CHECK(!parseLayoutParams({{"chromes", "x"}}).chromeGiven);
    // chrome= is not a region key.
    CHECK(!hasRegionKeys(parseLayoutParams({{"chrome", "fullbleed"}})));
}

static void testSingleRegions() {
    const LayoutParams p = parseLayoutParams({
        {"sidebar", "  plorg "},
        {"inspector", "none"},
        {"controls", "NONE"},
        {"seekbar", "waveform-seekbar"},
    });
    CHECK(p.sidebar && *p.sidebar == "plorg");
    CHECK(p.inspector && p.inspector->empty());
    CHECK(p.controls && p.controls->empty());
    CHECK(p.seekbar && *p.seekbar == "waveform-seekbar");
    CHECK(hasRegionKeys(p));
}

static void testEmptyValues() {
    // Window mode: an empty value means none.
    const LayoutParams w = parseLayoutParams({{"sidebar", ""}, {"pages", "  "}, {"titles", ""}});
    CHECK(w.sidebar && w.sidebar->empty());
    CHECK(w.pages && w.pages->empty());
    CHECK(w.titles && w.titles->empty());
    // Tabs mode: as in 0.2.0, an empty value is not given, so the default applies.
    const LayoutParams t = parseLayoutParams({{"mode", "tabs"}, {"sidebar", ""}, {"pages", " "}, {"titles", ""}});
    CHECK(!t.sidebar);
    CHECK(!t.pages);
    CHECK(!t.titles);
}

static void testLists() {
    const LayoutParams p = parseLayoutParams({{"pages", " simplaylist , ,none,albumart_ext,NONE, spectrum "}});
    CHECK(p.pages && (*p.pages == Names{"simplaylist", "albumart_ext", "spectrum"}));
    CHECK(hasRegionKeys(p));
    CHECK(parseLayoutParams({{"pages", "none"}}).pages->empty());
    CHECK((*parseLayoutParams({{"pages", "simplaylist"}}).pages == Names{"simplaylist"}));
}

static void testTitles() {
    // Empty items keep their place: an empty title keeps the built-in label.
    const LayoutParams p = parseLayoutParams({{"titles", " Playlist ,, Art "}});
    CHECK(p.titles && (*p.titles == Names{"Playlist", "", "Art"}));
    CHECK(hasRegionKeys(p));
    CHECK(parseLayoutParams({{"titles", "none"}}).titles->empty());
    // Tabs mode reads titles as 0.2.0 did: "none" is a label.
    CHECK((*parseLayoutParams({{"mode", "tabs"}, {"titles", "none"}}).titles == Names{"none"}));
    // A "none" item inside a list is a label.
    CHECK((*parseLayoutParams({{"titles", "A,none"}}).titles == Names{"A", "none"}));
}

static void testDrawers() {
    // Lists like pages=: items trimmed, empty and "none" items dropped, any element name.
    const LayoutParams p = parseLayoutParams({{"sidebar_drawer", " queue_manager , ,albumlist "},
                                              {"inspector_drawer", "cloud_browser,NONE,spectrum,lastfm_scrobbler,x"}});
    CHECK(p.sidebarDrawer && (*p.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK(p.inspectorDrawer && (*p.inspectorDrawer == Names{"cloud_browser", "spectrum", "lastfm_scrobbler", "x"}));
    CHECK(hasRegionKeys(p));
    // No cap and no candidate filter in the line.
    CHECK(parseLayoutParams({{"sidebar_drawer", "a,b,c,d,e"}}).sidebarDrawer->size() == 5);
    // none, any case, or empty: no drawer in window mode.
    CHECK(parseLayoutParams({{"sidebar_drawer", "none"}}).sidebarDrawer->empty());
    CHECK(parseLayoutParams({{"inspector_drawer", " None "}}).inspectorDrawer->empty());
    CHECK(parseLayoutParams({{"sidebar_drawer", ""}}).sidebarDrawer->empty());
    CHECK(parseLayoutParams({{"inspector_drawer", " \t"}}).inspectorDrawer->empty());
    // One key never sets the other.
    CHECK(!parseLayoutParams({{"sidebar_drawer", "albumlist"}}).inspectorDrawer);
    CHECK(!parseLayoutParams({{"inspector_drawer", "albumlist"}}).sidebarDrawer);
    // Tabs mode parses them (the plan ignores them); empty is "not given" there, as in 0.2.0.
    const LayoutParams t = parseLayoutParams({{"mode", "tabs"}, {"sidebar_drawer", "queue_manager"},
                                              {"inspector_drawer", ""}});
    CHECK(t.sidebarDrawer && (*t.sidebarDrawer == Names{"queue_manager"}));
    CHECK(!t.inspectorDrawer);
    CHECK(parseLayoutParams({{"mode", "tabs"}, {"sidebar_drawer", "none"}}).sidebarDrawer->empty());
}

static void testInspectorList() {
    // B2: inspector= is a list like pages=; a single value stays one page.
    CHECK((*parseLayoutParams({{"inspector", "biography"}}).inspector == Names{"biography"}));
    CHECK((*parseLayoutParams({{"inspector", " biography , jl_fileinfo "}}).inspector ==
           Names{"biography", "jl_fileinfo"}));
    CHECK((*parseLayoutParams({{"inspector", "jl_fileinfo,biography"}}).inspector == Names{"jl_fileinfo", "biography"}));
    // Empty and none items dropped; the parser keeps repeats (the plan drops them).
    CHECK((*parseLayoutParams({{"inspector", "biography,,NONE, jl_fileinfo,biography"}}).inspector ==
           Names{"biography", "jl_fileinfo", "biography"}));
    // "" and none mean none in window mode.
    for (const char* value : {"", " ", "none", "None", ",", "none, none"}) {
        const LayoutParams p = parseLayoutParams({{"inspector", value}});
        CHECK(p.inspector && p.inspector->empty());
        CHECK(hasRegionKeys(p));
    }
    // Tabs mode: empty is not given, as for every key there.
    CHECK(!parseLayoutParams({{"mode", "tabs"}, {"inspector", ""}}).inspector);
    CHECK(parseLayoutParams({{"mode", "tabs"}, {"inspector", "none"}}).inspector->empty());
    CHECK((*parseLayoutParams({{"mode", "tabs"}, {"inspector", "biography,jl_fileinfo"}}).inspector ==
           Names{"biography", "jl_fileinfo"}));
}

static void testParseNameList() {
    CHECK(parseNameList("").empty());
    CHECK(parseNameList("none").empty());
    CHECK(parseNameList(" , ,NONE").empty());
    CHECK((parseNameList("biography,jl_fileinfo") == Names{"biography", "jl_fileinfo"}));
    CHECK((parseNameList(" a ,\tb\t, none ,c") == Names{"a", "b", "c"}));
}

static void testRegionKeysEach() {
    for (const char* key : {"sidebar", "pages", "titles", "inspector", "controls", "seekbar", "sidebar_drawer",
                            "inspector_drawer"}) {
        CHECK(hasRegionKeys(parseLayoutParams({{key, "x"}})));
    }
    CHECK(!hasRegionKeys(parseLayoutParams({{"mode", "window"}, {"meter", "1"}, {"jl_host", "shell"}})));
}

int main() {
    testEmpty();
    testMode();
    testMeterDefaultsOff();
    testChromeGiven();
    testSingleRegions();
    testEmptyValues();
    testLists();
    testTitles();
    testDrawers();
    testInspectorList();
    testParseNameList();
    testRegionKeysEach();
    std::printf("ShellLayoutParams: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
