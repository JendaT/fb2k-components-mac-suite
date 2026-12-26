//
//  ShellSettingsTests.cpp
//  foo_jl_shell
//
//  Standalone unit tests for jl::shell::parseSettings and the stored forms.
//  Built and run by Scripts/run_tests.sh, which gates Scripts/build.sh.
//

#include "common/tests/Check.h"
#include "shell/ShellSettings.h"

#include <cstring>
#include <string>

using namespace jl::shell;
using Stored = std::map<std::string, std::string>;
using Names = std::vector<std::string>;

static bool sameSettings(const ShellSettings& a, const ShellSettings& b) {
    return a.preset == b.preset && a.look == b.look && a.sidebar == b.sidebar &&
           a.inspector == b.inspector && a.titlebar == b.titlebar && a.vis == b.vis &&
           a.sidebarDrawer == b.sidebarDrawer && a.inspectorDrawer == b.inspectorDrawer && a.paneMode == b.paneMode &&
           a.corners == b.corners && a.glass == b.glass && a.sidebarElement == b.sidebarElement &&
           a.playlistElement == b.playlistElement && a.controlsPlace == b.controlsPlace &&
           a.controlsWidth == b.controlsWidth;
}

TEST(Defaults) {
    const ShellSettings s = parseSettings({});
    CHECK(s.preset == Preset::BarBottom);
    CHECK(s.look == Look::Solid);
    CHECK(s.sidebar);
    CHECK(s.inspector);
    // Existing installs keep the full-bleed titlebar (D402: default unchanged).
    CHECK(s.titlebar == Titlebar::FullBleed);
    CHECK((s.vis == Names{"spectrum", "vectorscope"}));
    CHECK((s.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    CHECK((s.inspectorDrawer == Names{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    CHECK(s.paneMode == PaneMode::Vis);
    // Existing installs keep today's look.
    CHECK(s.corners == Corners::Standard);
    CHECK(s.glass == GlassStyle::Frosted);
    // Existing installs keep Playlist Organizer and SimPlaylist (D388).
    CHECK(s.sidebarElement == "plorg");
    CHECK(s.playlistElement == "simplaylist");
    // Existing installs keep the full-width bar (D401).
    CHECK(s.controlsPlace == ControlsPlace::Bar);
    CHECK(s.controlsWidth == 320);
}

TEST(KnownValues) {
    CHECK(parseSettings({{keys::kLayoutPreset, "bar_bottom"}}).preset == Preset::BarBottom);
    CHECK(parseSettings({{keys::kLayoutPreset, "wave_top"}}).preset == Preset::WaveTop);
    CHECK(parseSettings({{keys::kLayoutPreset, "layout_line"}}).preset == Preset::LayoutLine);
    CHECK(parseSettings({{keys::kLayoutPreset, " wave_top\t"}}).preset == Preset::WaveTop);
    CHECK(parseSettings({{keys::kAppearance, "solid"}}).look == Look::Solid);
    CHECK(parseSettings({{keys::kAppearance, "glass"}}).look == Look::Glass);
    CHECK(!parseSettings({{keys::kShowSidebar, "0"}}).sidebar);
    CHECK(parseSettings({{keys::kShowSidebar, "1"}}).sidebar);
    CHECK(!parseSettings({{keys::kShowInspector, "0"}}).inspector);
    CHECK(parseSettings({{keys::kFullBleed, "0"}}).titlebar == Titlebar::Standard);
    // One key never moves another.
    const ShellSettings s = parseSettings({{keys::kShowSidebar, "0"}});
    CHECK(s.inspector && s.titlebar == Titlebar::FullBleed && s.preset == Preset::BarBottom);
}

TEST(UnknownValues) {
    const ShellSettings s = parseSettings({
        {keys::kLayoutPreset, "Wave_Top"},  // values are exact
        {keys::kAppearance, "neon"},
        {keys::kShowSidebar, "2"},
        {keys::kShowInspector, ""},
        {keys::kFullBleed, "yes"},
        {keys::kVisElements, ""},
        {keys::kSidebarDrawer, ""},
        {keys::kInspectorDrawer, " , "},
        {keys::kPaneMode, "Spectrogram"},  // values are exact
        {keys::kCornerRadius, "Large"},    // values are exact
        {keys::kGlass, "CLEAR"},           // values are exact
        {keys::kSidebarElement, "Playlist-Picker"},  // values are exact
        {keys::kPlaylistElement, "Playlist"},        // values are exact
        {keys::kTitlebar, "Compact"},                // values are exact
        {"unrelated", "1"},
    });
    CHECK(sameSettings(s, ShellSettings()));
    CHECK(parseSettings({{keys::kLayoutPreset, ""}}).preset == Preset::BarBottom);
    CHECK(parseSettings({{keys::kShowSidebar, "-1"}}).sidebar);
    CHECK(!parseSettings({{keys::kShowSidebar, "2"}, {keys::kShowInspector, "0"}}).inspector);
}

TEST(VisNone) {
    CHECK(parseSettings({{keys::kVisElements, "none"}}).vis.empty());
    CHECK(parseSettings({{keys::kVisElements, " NONE "}}).vis.empty());
    CHECK(visToStored({}) == "none");
}

TEST(VisCandidateFilter) {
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

TEST(VisDeduplication) {
    CHECK((parseSettings({{keys::kVisElements, "spectrum,spectrum"}}).vis == Names{"spectrum"}));
    CHECK((parseSettings({{keys::kVisElements, "vectorscope,spectrum,vectorscope"}}).vis ==
           Names{"spectrum", "vectorscope"}));
}

TEST(RoundTrip) {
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
    s.titlebar = Titlebar::Compact;
    s.vis = {"vectorscope"};
    s.sidebarDrawer = {"albumlist"};
    s.inspectorDrawer = {};
    s.paneMode = PaneMode::SpectrogramOverPages;
    s.corners = Corners::Large;
    s.glass = GlassStyle::Clear;
    s.sidebarElement = "playlist-picker";
    s.playlistElement = "playlist";
    s.controlsPlace = ControlsPlace::Inspector;
    s.controlsWidth = 440;
    const Stored stored{
        {keys::kLayoutPreset, presetToStored(s.preset)},
        {keys::kAppearance, lookToStored(s.look)},
        {keys::kShowSidebar, s.sidebar ? "1" : "0"},
        {keys::kShowInspector, s.inspector ? "1" : "0"},
        {keys::kFullBleed, fullBleedFlagFor(s.titlebar) ? "1" : "0"},
        {keys::kTitlebar, titlebarToStored(s.titlebar)},
        {keys::kVisElements, visToStored(s.vis)},
        {keys::kSidebarDrawer, visToStored(s.sidebarDrawer)},
        {keys::kInspectorDrawer, visToStored(s.inspectorDrawer)},
        {keys::kPaneMode, paneModeToStored(s.paneMode)},
        {keys::kCornerRadius, cornersToStored(s.corners)},
        {keys::kGlass, glassStyleToStored(s.glass)},
        {keys::kSidebarElement, s.sidebarElement},
        {keys::kPlaylistElement, s.playlistElement},
        {keys::kControlsPlace, controlsPlaceToStored(s.controlsPlace)},
        {keys::kControlsWidth, "440"},
    };
    CHECK(sameSettings(parseSettings(stored), s));
}

TEST(KeyTable) {
    const auto& table = settingKeys();
    CHECK(table.size() == 16);
    int ints = 0;
    for (const SettingKey& key : table) {
        if (key.isInt) ++ints;
        CHECK(std::strchr(key.name, '.') == nullptr);  // the prefix is added once, by ShellConfig
    }
    CHECK(ints == 4);
}

// --- titlebar (P13c, D402-D404) -------------------------------------------

TEST(TitlebarMatrix) {
    CHECK(std::strcmp(keys::kTitlebar, "titlebar") == 0);
    bool found = false;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kTitlebar) == 0) found = !key.isInt;
    }
    CHECK(found);  // a setting, stored as a string

    // full_bleed absent, "0", "1" and unknown, for each titlebar value.
    const char* const legacy[] = {nullptr, "0", "1", "yes"};
    for (const char* bleed : legacy) {
        Stored base;
        if (bleed) base[keys::kFullBleed] = bleed;
        // No titlebar key, or one that isn't valid: the legacy int decides,
        // "0" Standard, anything else (absent included) FullBleed.
        const Titlebar fallback = (bleed && std::strcmp(bleed, "0") == 0) ? Titlebar::Standard : Titlebar::FullBleed;
        CHECK(parseSettings(base).titlebar == fallback);
        for (const char* unknown : {"", "Compact", "fullbleed", "full-bleed", "none", "1"}) {
            Stored stored = base;
            stored[keys::kTitlebar] = unknown;
            CHECK(parseSettings(stored).titlebar == fallback);
        }
        // A valid value wins, trimmed.
        const struct {
            const char* text;
            Titlebar titlebar;
        } valid[] = {
            {"standard", Titlebar::Standard},
            {"full_bleed", Titlebar::FullBleed},
            {"compact", Titlebar::Compact},
            {" compact\t", Titlebar::Compact},
            {"\tstandard ", Titlebar::Standard},
        };
        for (const auto& entry : valid) {
            Stored stored = base;
            stored[keys::kTitlebar] = entry.text;
            CHECK(parseSettings(stored).titlebar == entry.titlebar);
        }
    }
}

TEST(TitlebarRoundTrip) {
    for (Titlebar t : {Titlebar::Standard, Titlebar::FullBleed, Titlebar::Compact}) {
        CHECK(parseSettings({{keys::kTitlebar, titlebarToStored(t)}}).titlebar == t);
        // As Preferences writes it: both keys.
        const Stored both{{keys::kTitlebar, titlebarToStored(t)}, {keys::kFullBleed, fullBleedFlagFor(t) ? "1" : "0"}};
        CHECK(parseSettings(both).titlebar == t);
        // An older build reads only full_bleed: Standard stays Standard,
        // Compact reads as Full-bleed.
        const Stored legacyOnly{{keys::kFullBleed, fullBleedFlagFor(t) ? "1" : "0"}};
        CHECK(parseSettings(legacyOnly).titlebar == (t == Titlebar::Standard ? Titlebar::Standard : Titlebar::FullBleed));
    }
    CHECK(std::strcmp(titlebarToStored(Titlebar::Standard), "standard") == 0);
    CHECK(std::strcmp(titlebarToStored(Titlebar::FullBleed), "full_bleed") == 0);
    CHECK(std::strcmp(titlebarToStored(Titlebar::Compact), "compact") == 0);
    CHECK(!fullBleedFlagFor(Titlebar::Standard));
    CHECK(fullBleedFlagFor(Titlebar::FullBleed));
    CHECK(fullBleedFlagFor(Titlebar::Compact));
    // One key never moves another.
    const ShellSettings s = parseSettings({{keys::kTitlebar, "compact"}});
    CHECK(s.preset == Preset::BarBottom && s.look == Look::Solid && s.sidebar && s.inspector);
}

TEST(Candidates) {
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

TEST(StateKeysAreNotSettings) {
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

TEST(DrawerKeys) {
    CHECK(std::strcmp(keys::kSidebarDrawer, "sidebar_drawer") == 0);
    CHECK(std::strcmp(keys::kInspectorDrawer, "inspector_drawer") == 0);
    bool sidebar = false, inspector = false;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kSidebarDrawer) == 0) sidebar = !key.isInt;
        if (std::strcmp(key.name, keys::kInspectorDrawer) == 0) inspector = !key.isInt;
    }
    CHECK(sidebar && inspector);  // both settings, stored as strings
}

TEST(DrawerCandidates) {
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

TEST(DrawerParse) {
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

TEST(DrawerRoundTrip) {
    for (const Names& list : {Names{}, Names{"albumlist"}, Names{"queue_manager", "albumlist"},
                              Names{"cloud_browser", "queue_manager", "lastfm_scrobbler"}, kInspectorDefault}) {
        CHECK(parseSettings({{keys::kSidebarDrawer, visToStored(list)}}).sidebarDrawer == list);
        CHECK(parseSettings({{keys::kInspectorDrawer, visToStored(list)}}).inspectorDrawer == list);
    }
    CHECK(visToStored(kInspectorDefault) == "lastfm_scrobbler,tidal-browser,cloud_browser");
}

// --- Preferences' drawer rows (P12-4) --------------------------------------

TEST(DrawerRowFromList) {
    CHECK((drawerRowFromList({}) == DrawerRow{"", "", ""}));
    CHECK((drawerRowFromList({"albumlist"}) == DrawerRow{"albumlist", "", ""}));
    CHECK((drawerRowFromList(kSidebarDefault) == DrawerRow{"queue_manager", "albumlist", ""}));
    CHECK((drawerRowFromList(kInspectorDefault) == DrawerRow{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}));
    // A longer list (the layout line has no cap) shows its first three.
    CHECK((drawerRowFromList({"queue_manager", "albumlist", "lastfm_scrobbler", "tidal-browser"}) ==
           DrawerRow{"queue_manager", "albumlist", "lastfm_scrobbler"}));
}

TEST(DrawerChoice) {
    const DrawerRow sidebar{"queue_manager", "albumlist", ""};
    const DrawerRow inspector{"lastfm_scrobbler", "tidal-browser", "cloud_browser"};
    // A candidate not in the row fills a None position or replaces a tab.
    CHECK((drawerListAfterChoice(sidebar, 2, "lastfm_scrobbler") ==
           Names{"queue_manager", "albumlist", "lastfm_scrobbler"}));
    CHECK((drawerListAfterChoice(sidebar, 0, "tidal-browser") == Names{"tidal-browser", "albumlist"}));
    // A candidate already in the row swaps with the changed position.
    CHECK((drawerListAfterChoice(sidebar, 0, "albumlist") == Names{"albumlist", "queue_manager"}));
    CHECK((drawerListAfterChoice(sidebar, 1, "queue_manager") == Names{"albumlist", "queue_manager"}));
    CHECK((drawerListAfterChoice(inspector, 2, "lastfm_scrobbler") ==
           Names{"cloud_browser", "tidal-browser", "lastfm_scrobbler"}));
    CHECK((drawerListAfterChoice(inspector, 0, "tidal-browser") ==
           Names{"tidal-browser", "lastfm_scrobbler", "cloud_browser"}));
    // Swapping with None moves the tab to the end once compacted.
    CHECK((drawerListAfterChoice(sidebar, 2, "queue_manager") == Names{"albumlist", "queue_manager"}));
    CHECK((drawerListAfterChoice(DrawerRow{"queue_manager", "", ""}, 1, "queue_manager") ==
           Names{"queue_manager"}));
    // None is not a candidate: it never swaps, and the row compacts.
    CHECK((drawerListAfterChoice(inspector, 1, "") == Names{"lastfm_scrobbler", "cloud_browser"}));
    CHECK((drawerListAfterChoice(sidebar, 0, "") == Names{"albumlist"}));
    CHECK((drawerListAfterChoice(sidebar, 2, "") == Names{"queue_manager", "albumlist"}));
    CHECK(drawerListAfterChoice(DrawerRow{"albumlist", "", ""}, 0, "").empty());
    // A gap left of the choice closes.
    CHECK((drawerListAfterChoice(DrawerRow{"queue_manager", "", ""}, 2, "albumlist") ==
           Names{"queue_manager", "albumlist"}));
    // The same value, or a position past the row, changes nothing.
    CHECK((drawerListAfterChoice(sidebar, 1, "albumlist") == Names{"queue_manager", "albumlist"}));
    CHECK((drawerListAfterChoice(sidebar, 3, "cloud_browser") == Names{"queue_manager", "albumlist"}));
}

TEST(DrawerChoiceStores) {
    // What Preferences writes reads back as the list it chose, compacted;
    // an emptied row stores "none", which reads as no drawer, not the default.
    const auto storedRow = [](const Names& list) {
        return drawerRowFromList(parseSettings({{keys::kSidebarDrawer, visToStored(list)}}).sidebarDrawer);
    };
    const DrawerRow sidebar{"queue_manager", "albumlist", ""};
    CHECK((storedRow(drawerListAfterChoice(sidebar, 2, "queue_manager")) ==
           DrawerRow{"albumlist", "queue_manager", ""}));
    CHECK((storedRow(drawerListAfterChoice(sidebar, 0, "")) == DrawerRow{"albumlist", "", ""}));
    const Names emptied = drawerListAfterChoice(DrawerRow{"albumlist", "", ""}, 0, "");
    CHECK(visToStored(emptied) == "none");
    CHECK((storedRow(emptied) == DrawerRow{"", "", ""}));
    CHECK(visToStored(drawerListAfterChoice(DrawerRow{"lastfm_scrobbler", "tidal-browser", "cloud_browser"}, 1,
                                            "queue_manager")) == "lastfm_scrobbler,queue_manager,cloud_browser");
}

// --- pane modes (P12-5) -----------------------------------------------------

TEST(PaneModeKey) {
    CHECK(std::strcmp(keys::kPaneMode, "pane_mode") == 0);
    bool found = false;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kPaneMode) == 0) found = !key.isInt;
    }
    CHECK(found);  // a setting (the menus post the notification), stored as a string
}

TEST(PaneModeParse) {
    CHECK(parseSettings({{keys::kPaneMode, "vis"}}).paneMode == PaneMode::Vis);
    CHECK(parseSettings({{keys::kPaneMode, "spectrogram"}}).paneMode == PaneMode::Spectrogram);
    CHECK(parseSettings({{keys::kPaneMode, "spectrogram_over_pages"}}).paneMode == PaneMode::SpectrogramOverPages);
    CHECK(parseSettings({{keys::kPaneMode, " spectrogram\t"}}).paneMode == PaneMode::Spectrogram);  // trimmed
    // Unknown, empty and wrong-case values read as vis.
    for (const char* value : {"", "none", "Spectrogram", "SPECTROGRAM_OVER_PAGES", "Vis", "spectrogram,vis", "over"}) {
        CHECK(parseSettings({{keys::kPaneMode, value}}).paneMode == PaneMode::Vis);
    }
    // The mode never moves the visualisation list, and the other way round.
    const ShellSettings s = parseSettings({{keys::kPaneMode, "spectrogram"}, {keys::kVisElements, "none"}});
    CHECK(s.paneMode == PaneMode::Spectrogram && s.vis.empty());
    CHECK((parseSettings({{keys::kPaneMode, "spectrogram"}}).vis == Names{"spectrum", "vectorscope"}));
}

TEST(PaneModeRoundTrip) {
    for (PaneMode m : {PaneMode::Vis, PaneMode::Spectrogram, PaneMode::SpectrogramOverPages}) {
        CHECK(parseSettings({{keys::kPaneMode, paneModeToStored(m)}}).paneMode == m);
    }
    CHECK(std::strcmp(paneModeToStored(PaneMode::Vis), "vis") == 0);
    CHECK(std::strcmp(paneModeToStored(PaneMode::Spectrogram), "spectrogram") == 0);
    CHECK(std::strcmp(paneModeToStored(PaneMode::SpectrogramOverPages), "spectrogram_over_pages") == 0);
}

TEST(SpectrogramIsNoCandidate) {
    // No checkbox for it and no vis_elements change: it is the modes' alone.
    for (const VisCandidate& candidate : visCandidates()) CHECK(std::strcmp(candidate.element, "spectrogram") != 0);
    CHECK((parseSettings({{keys::kVisElements, "spectrogram"}}).vis == Names{"spectrum", "vectorscope"}));
    CHECK(paneKindOf("spectrogram") == PaneKind::Flexible);  // the full pane width
}

// --- look variants (P12-6) --------------------------------------------------

TEST(LookVariantKeys) {
    CHECK(std::strcmp(keys::kCornerRadius, "corner_radius") == 0);
    CHECK(std::strcmp(keys::kGlass, "glass") == 0);
    // Settings written by Preferences, stored as strings.
    int found = 0;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kCornerRadius) == 0 || std::strcmp(key.name, keys::kGlass) == 0) {
            CHECK(!key.isInt);
            ++found;
        }
    }
    CHECK(found == 2);
}

TEST(CornersParse) {
    CHECK(parseSettings({{keys::kCornerRadius, "standard"}}).corners == Corners::Standard);
    CHECK(parseSettings({{keys::kCornerRadius, "large"}}).corners == Corners::Large);
    CHECK(parseSettings({{keys::kCornerRadius, " large\t"}}).corners == Corners::Large);  // trimmed
    // Absent, unknown, empty and wrong-case values read as standard.
    CHECK(parseSettings({}).corners == Corners::Standard);
    for (const char* value : {"", "Large", "LARGE", "Standard", "big", "18", "large,standard"}) {
        CHECK(parseSettings({{keys::kCornerRadius, value}}).corners == Corners::Standard);
    }
    // One key never moves another.
    const ShellSettings s = parseSettings({{keys::kCornerRadius, "large"}});
    CHECK(s.glass == GlassStyle::Frosted && s.look == Look::Solid);
}

TEST(GlassParse) {
    CHECK(parseSettings({{keys::kGlass, "frosted"}}).glass == GlassStyle::Frosted);
    CHECK(parseSettings({{keys::kGlass, "clear"}}).glass == GlassStyle::Clear);
    CHECK(parseSettings({{keys::kGlass, "\tclear "}}).glass == GlassStyle::Clear);  // trimmed
    // Absent, unknown, empty and wrong-case values read as frosted.
    CHECK(parseSettings({}).glass == GlassStyle::Frosted);
    for (const char* value : {"", "Clear", "CLEAR", "Frosted", "glass", "solid", "clear,frosted"}) {
        CHECK(parseSettings({{keys::kGlass, value}}).glass == GlassStyle::Frosted);
    }
    // Stored independently of the look: Solid keeps a stored Clear for later.
    const ShellSettings s = parseSettings({{keys::kGlass, "clear"}, {keys::kAppearance, "solid"}});
    CHECK(s.glass == GlassStyle::Clear && s.look == Look::Solid && s.corners == Corners::Standard);
}

TEST(LookVariantRoundTrip) {
    for (Corners c : {Corners::Standard, Corners::Large}) {
        CHECK(parseSettings({{keys::kCornerRadius, cornersToStored(c)}}).corners == c);
    }
    for (GlassStyle g : {GlassStyle::Frosted, GlassStyle::Clear}) {
        CHECK(parseSettings({{keys::kGlass, glassStyleToStored(g)}}).glass == g);
    }
    CHECK(std::strcmp(cornersToStored(Corners::Standard), "standard") == 0);
    CHECK(std::strcmp(cornersToStored(Corners::Large), "large") == 0);
    CHECK(std::strcmp(glassStyleToStored(GlassStyle::Frosted), "frosted") == 0);
    CHECK(std::strcmp(glassStyleToStored(GlassStyle::Clear), "clear") == 0);
}

// --- element choices (P12-9) -------------------------------------------------

TEST(ElementChoiceKeys) {
    CHECK(std::strcmp(keys::kSidebarElement, "sidebar_element") == 0);
    CHECK(std::strcmp(keys::kPlaylistElement, "playlist_element") == 0);
    // Settings written by Preferences, stored as strings.
    int found = 0;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kSidebarElement) == 0 || std::strcmp(key.name, keys::kPlaylistElement) == 0) {
            CHECK(!key.isInt);
            ++found;
        }
    }
    CHECK(found == 2);
}

TEST(ElementChoices) {
    const auto& sidebar = sidebarElementChoices();
    CHECK(sidebar.size() == 2);
    CHECK(sidebar.size() == 2 && std::strcmp(sidebar[0].element, "plorg") == 0 &&
          std::strcmp(sidebar[0].title, "Playlist Organizer") == 0);
    CHECK(sidebar.size() == 2 && std::strcmp(sidebar[1].element, "playlist-picker") == 0 &&
          std::strcmp(sidebar[1].title, "Playlists (foobar2000)") == 0);
    const auto& playlist = playlistElementChoices();
    CHECK(playlist.size() == 3);
    CHECK(playlist.size() == 3 && std::strcmp(playlist[0].element, "simplaylist") == 0 &&
          std::strcmp(playlist[0].title, "SimPlaylist") == 0);
    CHECK(playlist.size() == 3 && std::strcmp(playlist[1].element, "playlist") == 0 &&
          std::strcmp(playlist[1].title, "Playlist (foobar2000)") == 0);
    // SimPlaylist 2.1's search element, its page (Browser) after the Playlist page (unified search, item 13).
    CHECK(playlist.size() == 3 && std::strcmp(playlist[2].element, "jl_search") == 0 &&
          std::strcmp(playlist[2].element, kSearchPageElement) == 0 &&
          std::strcmp(playlist[2].title, "SimPlaylist with Browser") == 0);
    // The defaults are the first choices.
    CHECK(ShellSettings().sidebarElement == sidebar[0].element);
    CHECK(ShellSettings().playlistElement == playlist[0].element);
}

TEST(ElementChoiceParse) {
    CHECK(parseSettings({{keys::kSidebarElement, "plorg"}}).sidebarElement == "plorg");
    CHECK(parseSettings({{keys::kSidebarElement, "playlist-picker"}}).sidebarElement == "playlist-picker");
    CHECK(parseSettings({{keys::kSidebarElement, " playlist-picker\t"}}).sidebarElement == "playlist-picker");  // trimmed
    CHECK(parseSettings({{keys::kPlaylistElement, "simplaylist"}}).playlistElement == "simplaylist");
    CHECK(parseSettings({{keys::kPlaylistElement, "playlist"}}).playlistElement == "playlist");
    CHECK(parseSettings({{keys::kPlaylistElement, "\tplaylist "}}).playlistElement == "playlist");  // trimmed
    CHECK(parseSettings({{keys::kPlaylistElement, "jl_search"}}).playlistElement == "jl_search");
    CHECK(parseSettings({{keys::kPlaylistElement, "JL_Search"}}).playlistElement == "simplaylist");  // exact, as the others
    // Absent, unknown, empty and wrong-case values read as the default; so do
    // hostable names that aren't choices, and the other key's choices.
    for (const char* value : {"", "Playlist-Picker", "PLORG", "playlist_picker", "playlist-picker,plorg", "queue_manager",
                              "playlist", "simplaylist", "none"}) {
        CHECK(parseSettings({{keys::kSidebarElement, value}}).sidebarElement == "plorg");
    }
    for (const char* value : {"", "Playlist", "SimPlaylist", "playlist-picker", "plorg", "albumlist", "playlist,simplaylist",
                              "none"}) {
        CHECK(parseSettings({{keys::kPlaylistElement, value}}).playlistElement == "simplaylist");
    }
    // The two keys are independent, and neither moves another setting.
    const ShellSettings s = parseSettings({{keys::kSidebarElement, "playlist-picker"}});
    CHECK(s.playlistElement == "simplaylist" && s.sidebar && s.preset == Preset::BarBottom);
    CHECK((s.sidebarDrawer == Names{"queue_manager", "albumlist"}));
    const ShellSettings t = parseSettings({{keys::kPlaylistElement, "playlist"}, {keys::kShowSidebar, "0"}});
    CHECK(t.sidebarElement == "plorg" && t.playlistElement == "playlist" && !t.sidebar);
}

// --- controls place (P13b) ---------------------------------------------------

TEST(ControlsPlaceKey) {
    CHECK(std::strcmp(keys::kControlsPlace, "controls_place") == 0);
    // A setting written by Preferences, stored as a string.
    int found = 0;
    for (const SettingKey& key : settingKeys()) {
        if (std::strcmp(key.name, keys::kControlsPlace) == 0) {
            CHECK(!key.isInt);
            ++found;
        }
    }
    CHECK(found == 1);
}

TEST(ControlsPlaceParse) {
    CHECK(parseSettings({{keys::kControlsPlace, "bar"}}).controlsPlace == ControlsPlace::Bar);
    CHECK(parseSettings({{keys::kControlsPlace, "sidebar"}}).controlsPlace == ControlsPlace::Sidebar);
    CHECK(parseSettings({{keys::kControlsPlace, "middle"}}).controlsPlace == ControlsPlace::Middle);
    CHECK(parseSettings({{keys::kControlsPlace, "inspector"}}).controlsPlace == ControlsPlace::Inspector);
    CHECK(parseSettings({{keys::kControlsPlace, " middle\t"}}).controlsPlace == ControlsPlace::Middle);  // trimmed
    // Absent, unknown, empty and wrong-case values read as the bar.
    for (const char* value : {"", "Sidebar", "MIDDLE", "left", "right", "column", "sidebar,inspector", "none", "1",
                              "bottom"}) {
        CHECK(parseSettings({{keys::kControlsPlace, value}}).controlsPlace == ControlsPlace::Bar);
    }
    // Independent of the preset (the plan decides where it counts) and of
    // every other key.
    const ShellSettings s = parseSettings({{keys::kControlsPlace, "sidebar"}, {keys::kShowSidebar, "0"}});
    CHECK(s.controlsPlace == ControlsPlace::Sidebar && !s.sidebar && s.preset == Preset::BarBottom);
    const ShellSettings t = parseSettings({{keys::kLayoutPreset, "wave_top"}});
    CHECK(t.controlsPlace == ControlsPlace::Bar && t.preset == Preset::WaveTop);
}

TEST(ControlsPlaceRoundTrip) {
    for (ControlsPlace p : {ControlsPlace::Bar, ControlsPlace::Sidebar, ControlsPlace::Middle, ControlsPlace::Inspector}) {
        CHECK(parseSettings({{keys::kControlsPlace, controlsPlaceToStored(p)}}).controlsPlace == p);
    }
    CHECK(std::strcmp(controlsPlaceToStored(ControlsPlace::Bar), "bar") == 0);
    CHECK(std::strcmp(controlsPlaceToStored(ControlsPlace::Sidebar), "sidebar") == 0);
    CHECK(std::strcmp(controlsPlaceToStored(ControlsPlace::Middle), "middle") == 0);
    CHECK(std::strcmp(controlsPlaceToStored(ControlsPlace::Inspector), "inspector") == 0);
}

TEST(ControlsWidthParse) {
    const auto width = [](const char* stored) { return parseSettings({{keys::kControlsWidth, stored}}).controlsWidth; };
    CHECK_EQ(width("333"), 333.0);
    CHECK_EQ(width("640"), 640.0);
    CHECK_EQ(width("641"), 640.0);
    CHECK_EQ(width("9223372036854775807"), 640.0);
    CHECK_EQ(width("0"), 320.0);
    CHECK_EQ(width("-500"), 320.0);
    for (const char* unknown : {"", "wide", "400.5", "400pt"}) CHECK_EQ(width(unknown), 320.0);
}

TEST(JoinedTitles) {
    CHECK(joinedTitles({}) == "");
    CHECK(joinedTitles({"Queue"}) == "Queue");
    CHECK(joinedTitles({"Queue", "Library"}) == "Queue and Library");
    CHECK(joinedTitles({"Last.fm", "Tidal", "Cloud"}) == "Last.fm, Tidal and Cloud");
    CHECK(joinedTitles({"A", "B", "C", "D"}) == "A, B, C and D");
}

TEST(Helpers) {
    CHECK(trimmed("  a b \t") == "a b");
    CHECK(trimmed(" \t ").empty());
    CHECK(equalsIgnoringCase("NoNe", "none"));
    CHECK(!equalsIgnoringCase("non", "none"));
}
