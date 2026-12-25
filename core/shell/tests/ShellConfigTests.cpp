//
//  ShellConfigTests.cpp
//  foo_jl_shell
//
//  Settings through the store, the quit order, and where log lines go.
//

#include "common/tests/Check.h"
#include "shell/QuitState.h"
#include "shell/ShellConfig.h"
#include "shell/ShellLog.h"

using namespace jl;
using namespace jl::shell;

namespace {

struct Fixture {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ShellConfig config{store};
};

struct Lines final : Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

}  // namespace

TEST(nothingStoredIsAnEmptyMapAndTheDefaults) {
    Fixture f;
    CHECK(f.config.loadStored().empty());
    const ShellSettings s = f.config.loadSettings(), d;
    CHECK(s.preset == d.preset && s.look == Look::Solid && s.titlebar == Titlebar::FullBleed);
    CHECK(s.vis == d.vis && s.sidebarDrawer == d.sidebarDrawer && s.inspectorDrawer == d.inspectorDrawer);
}

TEST(everySettingHasItsFullKeyAndType) {
    Fixture f;
    for (const SettingKey& key : settingKeys()) {
        if (key.isInt) f.store->setInt(std::string("foo_jl_shell.") + key.name, 0);
        else f.store->setString(std::string("foo_jl_shell.") + key.name, "x");
    }
    const auto stored = f.config.loadStored();
    CHECK_EQ(stored.size(), settingKeys().size());
    for (const SettingKey& key : settingKeys()) CHECK_EQ(stored.at(key.name), key.isInt ? "0" : "x");
}

TEST(anEmptyTextIsStoredAnAbsentOneIsNot) {
    Fixture f;
    f.config.saveString(keys::kVisElements, "");
    CHECK_EQ(f.config.loadStored().size(), 1);
    CHECK_EQ(f.config.loadStored().at(keys::kVisElements), "");
    CHECK_EQ(f.config.loadString(keys::kVisElements, "other"), "");
    CHECK_EQ(f.config.loadString(keys::kGlass, "other"), "other");
}

TEST(aValueOfTheOtherTypeCountsAsAbsent) {
    Fixture f;
    f.store->setInt("foo_jl_shell.layout_preset", 1);
    f.store->setString("foo_jl_shell.show_sidebar", "0");
    CHECK(f.config.loadStored().empty());
    CHECK(f.config.loadSettings().sidebar);
}

TEST(savedValuesReadBack) {
    Fixture f;
    f.config.saveString(keys::kLayoutPreset, "wave_top");
    f.config.saveBool(keys::kShowSidebar, false);
    f.config.saveInt(keys::kSidebarWidth, 312);
    CHECK_EQ(f.store->getString("foo_jl_shell.layout_preset", ""), "wave_top");
    CHECK_EQ(f.store->getInt("foo_jl_shell.show_sidebar", -1), 0);
    CHECK_EQ(f.config.loadInt(keys::kSidebarWidth, 0), 312);
    CHECK_EQ(f.config.loadInt(keys::kInspectorWidth, 7), 7);
    CHECK(f.config.loadSettings().preset == Preset::WaveTop);
    CHECK(!f.config.loadSettings().sidebar);
    CHECK_EQ(f.config.loadStored().count(keys::kSidebarWidth), 0);  // state, not a setting
}

TEST(suiteKeysHaveNoPrefix) {
    Fixture f;
    f.store->setInt("jl.browsing.enabled", 1);
    f.store->setString("jl.browsing.owner.browser", "id");
    CHECK_EQ(f.config.loadSuiteInt("jl.browsing.enabled", 0), 1);
    CHECK_EQ(f.config.loadSuiteString("jl.browsing.owner.browser"), "id");
    CHECK_EQ(f.config.loadSuiteString("jl.browsing.owner.other"), "");
}

TEST(onlyPostChangedTells) {
    Fixture f;
    int told = 0;
    auto token = f.config.changed.add([&](const SettingsChange& change) {
        ++told;
        CHECK(change.keys.empty() && change.sender == nullptr);
    });
    f.config.saveString(keys::kGlass, "clear");
    f.config.saveInt(keys::kPaneOpen, 1);
    CHECK_EQ(told, 0);
    f.config.postChanged();
    CHECK_EQ(told, 1);
    token.reset();
    f.config.postChanged();
    CHECK_EQ(told, 1);
}

TEST(quitRunsTheStagesInOrderWithTheFlagSet) {
    QuitState quit;
    std::string order;
    const auto note = [&](char c) { return [&order, &quit, c] { CHECK(quit.quitting()); order += c; }; };
    const auto c = quit.onQuit(QuitStage::Callbacks, note('c'));
    const auto a = quit.onQuit(QuitStage::Panels, note('a'));
    auto gone = quit.onQuit(QuitStage::Panels, note('x'));
    const auto b = quit.onQuit(QuitStage::Panels, note('b'));
    const auto w = quit.onQuit(QuitStage::Windows, note('w'));
    gone.reset();
    CHECK(!quit.quitting());
    quit.begin();
    CHECK(quit.quitting());
    CHECK_EQ(order, "wabc");
}

TEST(aSecondLogGetsLaterLinesOnly) {
    const auto console = std::make_shared<Lines>(), file = std::make_shared<Lines>(), late = std::make_shared<Lines>();
    ShellLog log(console);
    log.line("one");
    log.alsoTo(file);
    log.alsoTo(late);
    log.line("two");
    CHECK(console->lines == std::vector<std::string>({"one", "two"}));
    CHECK(file->lines == std::vector<std::string>({"two"}));
    CHECK(late->lines.empty());
}
