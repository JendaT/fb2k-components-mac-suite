//
//  IntakeSdkTests.cpp
//  foo_jl_intake
//
//  The settings in foobar2000's own store, a store that fails, and item paths
//  as foobar2000 on Windows has them.
//

#include "fb2k/tests/FakeHost.h"
#include "intake/IntakeLog.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakePlatform.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {
std::vector<std::string> g_log;
}

JL_COMPONENT_BEGIN(intake)
std::chrono::steady_clock::time_point steadyNow() { return {}; }
JL_COMPONENT_END

TEST(settings) {
    FakeStore &store = *host().store;
    g_context = "read";
    CHECK(config::getInt("log_level", 5) == 5 && config::getString("cli_path", "none") == "none", "absent");
    store.ints["foo_jl_intake.log_level"] = 0;
    store.strings["foo_jl_intake.cli_path"] = " D:\\intake.exe ";
    store.strings["foo_jl_intake.watch_folders"] = "D:\\Music\nMusic";
    store.strings["foo_jl_intake.bun_path"] = "";
    CHECK_EQ(config::getString("bun_path", "none"), "", "an empty text is a text");
    const IntakeSettings s = config::load();
    CHECK(s.logLevel == 0 && s.cliPath == "D:\\intake.exe", "the store's values");
    CHECK(s.watchFolders.size() == 1 && s.ignoredWatchFolders.size() == 1, "in this system's paths");

    g_context = "write";
    config::setInt("auto_scan", 0);
    config::setString("rules_dir", "D:\\rules");
    config::setInt("tint_new", 0x112233FF);
    CHECK(store.ints["foo_jl_intake.auto_scan"] == 0 && store.strings["foo_jl_intake.rules_dir"] == "D:\\rules", "the keys");
    CHECK(config::loadPalette() != IntakePalette(), "a colour");
    config::deleteInt("tint_new");
    CHECK(!store.ints.contains("foo_jl_intake.tint_new") && config::loadPalette() == IntakePalette(), "and its default again");

    g_context = "failure";
    setLogBackend([](LogLevel, const char *line) { g_log.push_back(line); });
    store.broken = true;
    CHECK(config::getInt("log_level", 5) == 5 && config::getString("cli_path", "none") == "none", "the default");
    config::setInt("auto_scan", 1);
    config::setString("rules_dir", "");
    config::deleteInt("tint_new");
    config::setInt("log_file", 1);
    store.broken = false;
    setLogBackend(nullptr);
    CHECK(g_log == (std::vector<std::string>{"[intake] could not save the setting auto_scan",
                                             "[intake] could not save the setting rules_dir",
                                             "[intake] could not reset the setting tint_new",
                                             "[intake] could not save the setting log_file"}),
          "one line each");
}

TEST(itemPaths) {
    host();
    g_context = "paths";
    pfc::string8 scratch;
    bool refused = true;
    const auto pathOf = [&](const char *path) {
        const char *out = intakeNativePath(path, scratch, nullptr, &refused);
        return std::string(out ? out : "-");
    };
    CHECK_EQ(pathOf("file://D:\\Music\\a.flac"), "file://D:\\Music\\a.flac", "as given");
    CHECK_EQ(pathOf("\\\\nas\\music\\a.flac"), "\\\\nas\\music\\a.flac", "a share");
    CHECK(pathOf("mac-volume://AB-1/a.flac") == "-" && pathOf("http://x") == "-" && pathOf("") == "-" && pathOf(nullptr) == "-",
          "nothing else");
    CHECK(!refused && !resetSlowVolumes("refresh"), "no volume is ever slow");
}
