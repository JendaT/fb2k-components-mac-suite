//
//  ShellPrefsTests.cpp
//  foo_jl_shell
//
//  What the page shows and, for each change, exactly what is written and
//  told.
//

#include "common/tests/Check.h"
#include "shell/ShellPrefs.h"

#include <algorithm>
#include <memory>
#include <set>

using namespace jl;
using namespace jl::shell;

namespace {

/// Records the writes; reads go to a store in memory.
struct RecordingStore final : SettingsStore {
    std::shared_ptr<SettingsStore> memory = makeMemorySettings();
    std::string& calls;
    explicit RecordingStore(std::string& c) : calls(c) {}
    void add(const std::string& key, const std::string& value) { calls += key.substr(ShellConfig::kPrefix.size()) + "=" + value + ";"; }

    std::int64_t getInt(const std::string& k, std::int64_t d) override { return memory->getInt(k, d); }
    double getFloat(const std::string& k, double d) override { return memory->getFloat(k, d); }
    bool getBool(const std::string& k, bool d) override { return memory->getBool(k, d); }
    std::string getString(const std::string& k, const std::string& d) override { return memory->getString(k, d); }
    Bytes getBlob(const std::string& k) override { return memory->getBlob(k); }
    void setInt(const std::string& k, std::int64_t v) override { add(k, std::to_string(v)); memory->setInt(k, v); }
    void setFloat(const std::string& k, double v) override { add(k, "float"); memory->setFloat(k, v); }
    void setBool(const std::string& k, bool v) override { add(k, v ? "1" : "0"); memory->setBool(k, v); }
    void setString(const std::string& k, const std::string& v) override { add(k, v); memory->setString(k, v); }
    void setBlob(const std::string& k, ByteView v) override { add(k, "blob"); memory->setBlob(k, v); }
    void erase(const std::string& k) override { add(k, "erased"); memory->erase(k); }
    std::vector<std::string> keys(const std::string& p) override { return memory->keys(p); }
    void transaction(const std::function<void()>& body) override { memory->transaction(body); }
    void flush() override {}
    Presence presence(const std::string& k) override { return memory->presence(k); }
};

struct Fixture : ShellPrefs::Platform {
    std::string calls;
    std::set<std::string> missing;
    ShellPrefs::SystemFacts system{false, false, true};
    ShellConfig config{std::make_shared<RecordingStore>(calls)};
    SettingsChanged::Token told = config.changed.add([this](const SettingsChange&) { calls += "told"; });
    ObserverList<>::Token again = config.compactChosenAgain.add([this] { calls += "again"; });
    std::unique_ptr<ShellPrefs> prefs;

    ShellPrefs::SystemFacts facts() override { return system; }
    bool installed(const std::string& element) override { return !missing.contains(element); }
    std::string displayName(const std::string&) override { return ""; }

    void set(const char* key, const std::string& value) { config.store().setString(ShellConfig::fullKey(key), value); }
    ShellPrefs& page() {
        if (!prefs) {
            calls.clear();
            prefs = std::make_unique<ShellPrefs>(config, *this);
        }
        return *prefs;
    }
    PrefsRow row(const std::string& id) {
        for (PrefsRow& r : page().rows()) {
            if (r.setting.id == id) return r;
        }
        CHECK(false);
        return {};
    }
    double shown(const std::string& id) { return page().shown(row(id)); }
    bool enabled(const std::string& id) { return page().enabled(row(id)); }
    /// What the change wrote and told.
    std::string pick(const std::string& id, double value) {
        const PrefsRow r = row(id);
        calls.clear();
        CHECK(page().change(r, value));
        return calls;
    }
};

constexpr int kNone = -1;

int candidate(const std::string& element) {
    const auto& all = drawerCandidates();
    const auto found = std::find_if(all.begin(), all.end(), [&](const DrawerCandidate& c) { return element == c.element; });
    CHECK(found != all.end());
    return static_cast<int>(found - all.begin());
}

}  // namespace

TEST(openingWritesNothing) {
    Fixture f;
    f.page().load();
    (void)f.page().rows();
    CHECK_EQ(f.calls, "");
}

TEST(rowsInPageOrder) {
    Fixture f;
    std::string ids;
    for (const PrefsRow& r : f.page().rows()) ids += (r.setting.kind == SettingRow::Kind::Heading ? "[" + r.setting.label + "]" : r.setting.id) + " ";
    CHECK_EQ(ids, "[Layout] layout_preset controls_place controls_width sidebar_element playlist_element [Panels] show_sidebar show_inspector "
                  "[Drawers] sidebar_drawer.0 sidebar_drawer.1 sidebar_drawer.2 inspector_drawer.0 inspector_drawer.1 inspector_drawer.2 "
                  "[Visualisation pane] vis.spectrum vis.vectorscope [Appearance] appearance glass corner_radius titlebar ");
    for (const PrefsRow& r : f.page().rows()) {
        CHECK_EQ(r.offered.size(), r.setting.choices.size());
        CHECK(r.help.empty() || std::find(r.helps.begin(), r.helps.end(), r.help) != r.helps.end());
        CHECK_EQ(r.helps.empty(), r.helpLines == 0);
    }
}

TEST(layoutAlwaysWritesAndDecidesWhatCounts) {
    Fixture f;
    CHECK_EQ(f.shown("layout_preset"), 0);
    CHECK(!f.enabled("controls_place") && f.enabled("show_sidebar"));
    CHECK_EQ(f.pick("layout_preset", 0), "layout_preset=bar_bottom;told");
    CHECK_EQ(f.pick("layout_preset", 1), "layout_preset=wave_top;told");
    CHECK(f.enabled("controls_place") && f.enabled("show_sidebar") && f.row("show_inspector").help.empty());
    CHECK(f.row("layout_preset").help.starts_with("A large waveform"));
    CHECK_EQ(f.pick("layout_preset", 2), "layout_preset=layout_line;told");
    CHECK(!f.enabled("controls_place") && !f.enabled("show_sidebar") && !f.enabled("show_inspector"));
    CHECK_EQ(f.row("show_inspector").help, "Set by the layout line.");
    CHECK(f.enabled("sidebar_element") && f.enabled("sidebar_drawer.0"));
}

TEST(thePlaceInEffectWritesNothing) {
    Fixture f;
    CHECK_EQ(f.pick("controls_place", 0), "");
    CHECK_EQ(f.pick("controls_place", 2), "controls_place=middle;told");
    CHECK_EQ(f.pick("controls_place", 2), "");
    CHECK_EQ(f.shown("controls_place"), 2);
    CHECK_EQ(f.pick("controls_place", 0), "controls_place=bar;told");
}

TEST(theControlsWidth) {
    Fixture f;
    CHECK_EQ(f.shown("controls_width"), 320);
    CHECK(f.enabled("controls_width"));
    CHECK_EQ(settingText(f.row("controls_width").setting, f.config.store()), "320 pt");
    CHECK_EQ(f.pick("controls_width", 320), "");
    CHECK_EQ(f.pick("controls_width", 404), "controls_width=400;told");
    CHECK_EQ(f.pick("controls_width", 396), "");
    CHECK_EQ(f.shown("controls_width"), 400);
    CHECK_EQ(f.pick("controls_width", 9999), "controls_width=640;told");
    // Under Waveform on top nothing shares a band; the stored one is kept.
    f.pick("layout_preset", 1);
    CHECK(!f.enabled("controls_width"));
    CHECK_EQ(f.shown("controls_width"), 640);
    f.pick("layout_preset", 2);
    CHECK(f.enabled("controls_width"));
}

TEST(theElementInEffectWritesNothing) {
    Fixture f;
    CHECK_EQ(f.row("show_sidebar").setting.label, "Sidebar: Playlist Organizer");
    CHECK_EQ(f.pick("sidebar_element", 0), "");
    CHECK_EQ(f.pick("playlist_element", 0), "");
    CHECK_EQ(f.pick("sidebar_element", 1), "sidebar_element=playlist-picker;told");
    CHECK_EQ(f.row("show_sidebar").setting.label, std::string("Sidebar: ") + sidebarElementChoices()[1].title);
    CHECK_EQ(f.pick("sidebar_element", 1), "");
    CHECK_EQ(f.pick("playlist_element", 2), "playlist_element=jl_search;told");
    CHECK_EQ(f.shown("playlist_element"), 2);
}

TEST(elementsThatAreNotInstalled) {
    Fixture f;
    f.missing = {"plorg", "vectorscope", "jl_fileinfo"};
    const PrefsRow sidebar = f.row("sidebar_element");
    CHECK(!sidebar.offered[0] && sidebar.offered[1]);
    CHECK_EQ(sidebar.setting.choices[0].second, "Playlist Organizer (not installed)");
    CHECK_EQ(f.shown("sidebar_element"), 0);  // stored, so it still shows
    CHECK_EQ(f.row("show_sidebar").setting.label, "Sidebar: Playlist Organizer (not installed)");
    CHECK(!f.enabled("show_sidebar"));
    CHECK_EQ(f.row("show_inspector").setting.label, "Inspector: Biography");
    CHECK(f.enabled("show_inspector"));
    CHECK(!f.enabled("vis.vectorscope"));
    CHECK_EQ(f.shown("vis.vectorscope"), 1);
    CHECK_EQ(f.pick("vis.spectrum", 0), "vis_elements=vectorscope;told");  // kept for when it is installed

    f.missing.insert("biography");
    f.page().load();
    CHECK_EQ(f.row("show_inspector").setting.label, "Inspector: Biography and File Info (not installed)");
    CHECK(!f.enabled("show_inspector"));
}

TEST(checkboxesAlwaysWrite) {
    Fixture f;
    CHECK_EQ(f.pick("show_sidebar", 0), "show_sidebar=0;told");
    CHECK_EQ(f.pick("show_sidebar", 0), "show_sidebar=0;told");
    CHECK_EQ(f.pick("show_inspector", 1), "show_inspector=1;told");
    CHECK_EQ(f.pick("vis.spectrum", 0), "vis_elements=vectorscope;told");
    CHECK_EQ(f.pick("vis.vectorscope", 0), "vis_elements=none;told");
    CHECK_EQ(f.pick("vis.vectorscope", 1), "vis_elements=vectorscope;told");
    CHECK_EQ(f.pick("vis.spectrum", 1), "vis_elements=spectrum,vectorscope;told");
}

TEST(drawerTabs) {
    Fixture f;
    const auto& all = drawerCandidates();
    CHECK(all.size() >= 3);
    const std::string a = all[0].element, b = all[1].element, c = all[2].element;
    f.set(keys::kSidebarDrawer, a + "," + b);
    f.set(keys::kInspectorDrawer, c);
    CHECK_EQ(f.shown("sidebar_drawer.0"), candidate(a));
    CHECK_EQ(f.shown("sidebar_drawer.1"), candidate(b));
    CHECK_EQ(f.shown("sidebar_drawer.2"), kNone);
    CHECK_EQ(f.pick("sidebar_drawer.0", candidate(a)), "");
    CHECK_EQ(f.pick("sidebar_drawer.2", kNone), "");
    CHECK_EQ(f.pick("sidebar_drawer.0", candidate(b)), "sidebar_drawer=" + b + "," + a + ";told");  // a swap
    CHECK_EQ(f.shown("sidebar_drawer.1"), candidate(a));
    CHECK_EQ(f.pick("sidebar_drawer.0", kNone), "sidebar_drawer=" + a + ";told");
    CHECK_EQ(f.shown("sidebar_drawer.0"), candidate(a));  // compacted
    CHECK_EQ(f.shown("sidebar_drawer.1"), kNone);
    CHECK_EQ(f.pick("sidebar_drawer.0", kNone), "sidebar_drawer=none;told");
    CHECK_EQ(f.pick("inspector_drawer.1", candidate(a)), "inspector_drawer=" + c + "," + a + ";told");

    const PrefsRow row = f.row("sidebar_drawer.0");
    CHECK_EQ(row.setting.choices[0].second, "None");
    CHECK(row.offered[0] && !row.offered[1] && row.offered[2] && !row.offered[3]);  // a and c are in the inspector's
    CHECK_EQ(row.spokenName, "Sidebar drawer, tab 1");
    CHECK_EQ(f.row("inspector_drawer.2").spokenName, "Inspector drawer, tab 3");
    CHECK(!row.setting.sameLine && f.row("sidebar_drawer.1").setting.sameLine);
}

TEST(looksAlwaysWrite) {
    Fixture f;
    CHECK_EQ(f.shown("appearance"), static_cast<int>(Look::Solid));
    CHECK(!f.enabled("glass"));
    CHECK_EQ(f.pick("appearance", static_cast<int>(Look::Solid)), "appearance=solid;told");
    CHECK_EQ(f.pick("appearance", static_cast<int>(Look::Glass)), "appearance=glass;told");
    CHECK(f.enabled("glass"));
    CHECK_EQ(f.pick("glass", 1), "glass=clear;told");
    CHECK_EQ(f.pick("glass", 1), "glass=clear;told");
    CHECK_EQ(f.pick("corner_radius", 1), "corner_radius=large;told");
    CHECK_EQ(f.pick("corner_radius", 0), "corner_radius=standard;told");
}

TEST(notesFollowTheSystem) {
    Fixture f;
    CHECK_EQ(f.row("appearance").help, "");
    CHECK_EQ(f.row("appearance").helps.size(), 1);
    f.system = {true, true, true};
    f.pick("appearance", static_cast<int>(Look::Glass));
    CHECK(!f.enabled("glass"));
    CHECK_EQ(f.row("glass").help, "");
    CHECK_EQ(f.row("appearance").help, "");  // read when the page appears
    f.page().load();
    CHECK_EQ(f.row("appearance").help, "Reduce transparency is on in System Settings, so Refined is used.");
    f.system = {false, true, false};
    f.page().load();
    CHECK(f.enabled("glass"));
    CHECK_EQ(f.row("glass").help, "Increase contrast is on in System Settings, so Frosted is used.");
    CHECK_EQ(f.row("appearance").help, "Before macOS 26, Glass is a translucent window without Liquid Glass.");
    CHECK_EQ(f.row("appearance").helps.size(), 2);
}

TEST(theTitlebarInEffectWritesNothing) {
    Fixture f;
    CHECK_EQ(f.shown("titlebar"), 1);
    CHECK_EQ(f.pick("titlebar", 1), "");
    CHECK_EQ(f.pick("titlebar", 2), "titlebar=compact;full_bleed=1;told");
    CHECK(f.row("titlebar").help.starts_with("No titlebar strip"));
    CHECK_EQ(f.pick("titlebar", 2), "again");
    CHECK_EQ(f.pick("titlebar", 0), "titlebar=standard;full_bleed=0;told");
    CHECK_EQ(f.pick("titlebar", 0), "");
}

TEST(aValueNoRowHasIsRefused) {
    Fixture f;
    for (const PrefsRow& r : f.page().rows()) {
        if (r.setting.kind != SettingRow::Kind::Choice) continue;
        CHECK(!f.page().change(r, 99));
        CHECK(!f.page().change(r, -2));
    }
    CHECK_EQ(f.calls, "");
}

TEST(anElementThatIsNotInstalledIsRefused) {
    Fixture f;
    f.missing = {"plorg", "playlist-picker", "queue_manager"};
    f.set(keys::kSidebarDrawer, "queue_manager");
    const PrefsRow sidebar = f.row("sidebar_element");
    CHECK(!f.page().change(sidebar, 1));
    CHECK(!f.page().change(f.row("sidebar_drawer.1"), candidate("queue_manager")));
    CHECK_EQ(f.calls, "");
    // The stored one still shows, and picking it again is no change.
    CHECK_EQ(f.pick("sidebar_element", 0), "");
    CHECK_EQ(f.pick("sidebar_drawer.0", candidate("queue_manager")), "");
}

TEST(anElementInTheOtherDrawerIsRefused) {
    Fixture f;
    const auto& all = drawerCandidates();
    f.set(keys::kSidebarDrawer, all[0].element);
    f.set(keys::kInspectorDrawer, all[1].element);
    for (const char* position : {".0", ".1", ".2"}) {
        CHECK(!f.page().change(f.row(std::string(keys::kInspectorDrawer) + position), 0));
        CHECK(!f.page().change(f.row(std::string(keys::kSidebarDrawer) + position), 1));
    }
    CHECK_EQ(f.calls, "");
    CHECK_EQ(f.pick("sidebar_drawer.0", kNone), "sidebar_drawer=none;told");
    CHECK_EQ(f.pick("inspector_drawer.1", 0), std::string("inspector_drawer=") + all[1].element + "," + all[0].element + ";told");  // free now
}
