//
//  IntakeSettingsTests.cpp
//  foo_jl_intake
//
//  What is read from the settings: the defaults, every key, values nobody
//  should have stored, and folder lists in both systems' paths.
//

#include "intake/IntakeSettings.h"

#include "intake/IntakeTint.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using Texts = std::vector<std::string>;

TEST(defaults) {
    g_context = "defaults";
    const auto store = jl::makeMemorySettings();
    const IntakeSettings s = config::load(*store, 1, kPosix);
    CHECK(s.cliPath.empty() && !s.useBundledCli && s.bunPath.empty() && s.rulesDir.empty(), "no CLI");
    CHECK(s.logLevel == 1 && !s.decorStats && !s.logFile, "the log");
    CHECK(s.watchFolders.empty() && s.ignoredWatchFolders.empty() && s.shareLinks.empty() && s.ignoredShareLinks.empty(), "no folders");
    CHECK(s.confirmReject && s.confirmGc && s.autoScan, "both questions and the scan are on");
    CHECK(s.palette == IntakePalette() && s.tintProblems.empty(), "the colours");
    CHECK_EQ(config::load(*store, 2, kPosix).logLevel, 2, "a debug build says more");
}

TEST(everyKey) {
    g_context = "keys";
    const auto store = jl::makeMemorySettings();
    store->setString("foo_jl_intake.cli_path", "  /m/intake \n");
    store->setInt("foo_jl_intake.use_bundled_cli", 1);
    store->setString("foo_jl_intake.bun_path", "/m/bun ");
    store->setString("foo_jl_intake.rules_dir", "\t/m/rules");
    store->setInt("foo_jl_intake.log_level", 0);
    store->setInt("foo_jl_intake.decor_stats", 1);
    store->setInt("foo_jl_intake.log_file", 1);
    store->setString("foo_jl_intake.watch_folders", "/m/a\nb\n/m/c/");
    store->setString("foo_jl_intake.share_links", "/m/link/\n~/x\n/");
    store->setInt("foo_jl_intake.confirm_reject", 0);
    store->setInt("foo_jl_intake.confirm_gc", 0);
    store->setInt("foo_jl_intake.auto_scan", 0);
    store->setInt("foo_jl_intake.tint_new", 0x11223344);
    store->setInt("foo_jl_intake.tint_placed", 0);
    store->setInt("foo_jl_intake.tint_review", -5);
    const IntakeSettings s = config::load(*store, 1, kPosix);
    CHECK(s.cliPath == "/m/intake" && s.bunPath == "/m/bun" && s.rulesDir == "/m/rules" && s.useBundledCli, "the CLI, trimmed");
    CHECK(s.logLevel == 0 && s.decorStats && s.logFile, "the log");
    CHECK(s.watchFolders == (Texts{"/m/a", "/m/c/"}) && s.ignoredWatchFolders == Texts{"b"}, "folders as they were written");
    CHECK(s.shareLinks == Texts{"/m/link"} && s.ignoredShareLinks == Texts{"~/x"}, "links are cleaned");
    CHECK(!s.confirmReject && !s.confirmGc && !s.autoScan, "off");
    CHECK(tintOf(s.palette, TintSlot::New) == 0x11223344u && tintOf(s.palette, TintSlot::Placed) == 0u, "two colours");
    CHECK(tintOf(s.palette, TintSlot::Review) == tintOf(IntakePalette(), TintSlot::Review) && s.tintProblems.size() == 1,
          "a value that is no colour gives the default and one line");
    CHECK(config::loadPalette(*store) == s.palette, "the colours alone");

    g_context = "odd";
    store->setInt("foo_jl_intake.log_level", 7);
    CHECK_EQ(config::load(*store, 1, kPosix).logLevel, 2, "at most 2");
    store->setInt("foo_jl_intake.log_level", -1);
    CHECK_EQ(config::load(*store, 1, kPosix).logLevel, 0, "at least 0");
    store->setInt("foo_jl_intake.confirm_gc", 9);
    CHECK(config::load(*store, 1, kPosix).confirmGc, "anything but 0 is on");
    CHECK(!config::load(*store, 1, kPosix).confirmReject, "each question has its own");
}

TEST(foldersOnWindows) {
    g_context = "Windows";
    const auto store = jl::makeMemorySettings();
    store->setString("foo_jl_intake.watch_folders", "D:\\a\n/m/a\n\\\\nas\\b");
    store->setString("foo_jl_intake.share_links", "D:\\link\n/m/link");
    const IntakeSettings s = config::load(*store, 1, kWindows);
    CHECK(s.watchFolders.size() == 2 && s.ignoredWatchFolders == Texts{"/m/a"}, "a drive and a share");
    CHECK(s.shareLinks.size() == 1 && s.ignoredShareLinks == Texts{"/m/link"}, "a link");
}
