// The menu and its clicks (IntakeActionMenu), against the sessions recorded from the Mac's component:
// tests/ActionScenario.h and PlacementScenario.h.
#include "intake/tests/ActionsMenu.h"

using namespace jl::intake;
using actions::Menu;
using actions::Texts;

TEST(sessions) { actions::asRecorded({"swap", "the other items"}); }

namespace {

const SelectedIncome kNoRows = [](const RootIds &, const std::shared_ptr<const IntakeView> &) { return SelectedIncomeRows(); };

std::string titles(const ActionTable &table) {
    std::string out;
    for (const ActionEntry &e : table.entries) out += "[" + e.title + "]";
    return out;
}

} // namespace

TEST(onWindows) {
    g_context = "Windows";
    actions::World world(kWindows);
    actions::listen(world);
    world.info.cli.cli = "0.6.0";
    world.info.cli.commands = {"tags", "tag-apply"};
    world.info.incomeFolders = {"C:\\Income"};
    IntakeRecord &r = world.album(1, IntakeStatus::Resolved);
    r.rootPath = "C:\\Income\\One";
    world.publish();
    Menu menu(world);
    menu.startRunScan();
    world.executor->runAll();
    CHECK(titles(menu.menuOf({"c:\\Income\\One\\CD 1\\a.flac"})).find("Propose") != std::string::npos, "an album by its path");
    const std::string find = "[Find intake record for this folder…]";
    CHECK(titles(menu.menuOf({"D:\\Music\\Other\\CD 1\\a.flac", "D:\\Music\\Other\\CD 2\\b.flac"})).find(find) != std::string::npos, "a folder of two discs");
    CHECK(titles(menu.menuOf({"\\\\nas\\music\\Other\\a.flac"})).find(find) != std::string::npos, "on a share");
    CHECK(titles(menu.menuOf({"c:/Income/New/a.flac"})).find(find) == std::string::npos, "never one of the income's");
    setLogBackend(nullptr);
}

TEST(clicksThatRunNothing) {
    g_context = "clicks";
    actions::World world;
    actions::listen(world);
    world.album(1, IntakeStatus::Resolved);
    world.publish();
    Menu menu(world);
    menu.startRunScan();
    world.executor->runAll();
    menu.menu({1});
    const Texts seen = world.seen;
    CHECK(!menu.ids.empty(), "a menu");
    menu.core().choose(menu.ids[0] + static_cast<std::uint32_t>(menu.ids.size()), kNoRows);
    CHECK(world.seen.size() == seen.size() + 1 && world.seen.back().find("not from the latest intake menu") != std::string::npos, "an item beyond the last");
    const std::uint32_t before = menu.ids[0];
    menu.menu({1});
    menu.core().choose(before, kNoRows);
    world.executor->runAll();
    CHECK(world.processes->calls.empty() && world.seen.back().find("not from the latest intake menu") != std::string::npos, "the menu before");
    menu.shutdown();
    const size_t quiet = world.seen.size();
    menu.core().choose(menu.ids[0], kNoRows);
    CHECK(menu.menu({1}).entries.empty() && world.seen.size() == quiet && world.processes->calls.empty(), "after quit");
    setLogBackend(nullptr);
}

// A selection with rows nobody could look up: the others are swapped, and the user is told.
TEST(swapWithASlowVolume) {
    g_context = "swap";
    actions::World world;
    actions::listen(world);
    IntakeRecord &r = world.album(1, IntakeStatus::Placed);
    r.hasPlaced = r.placedVerified = true;
    r.placedTargetPath = "/Library/1";
    world.publish();
    Menu menu(world);
    menu.startRunScan();
    menu.startRunScan();
    world.executor->runAll();
    CHECK_EQ(world.parts, "tags begin in /cache;setup begins in /cache;", "one start");
    const ActionTable table = menu.menuOf({world.pathOf({1, 0, "a.flac"}), "mac-volume://slow/1"});
    for (size_t i = 0; i < table.entries.size(); i++) {
        if (table.entries[i].title.starts_with("Swap")) menu.click(i);
    }
    const auto said = [&](const std::string &what) {
        return std::ranges::any_of(world.seen, [&](const std::string &line) { return line.find(what) != std::string::npos; });
    };
    CHECK(said("Info [intake] swap: 1 selected row(s) on a slow volume could not be checked and are left as they are"), "told");
    CHECK(said("swap of 1") && said("swapping 1 row(s)"), "the other is swapped");
    setLogBackend(nullptr);
}

// A run that goes on is watched until quit, then left alone.
TEST(quitStopsWatching) {
    g_context = "quit";
    actions::World world;
    actions::listen(world);
    world.album(1, IntakeStatus::Approved);
    world.publish();
    RunFile file;
    file.command = CliCommand::Execute;
    file.pid = 99;
    file.start.seconds = 5;
    file.ids = {actions::id(1)};
    file.output = runOutputName("execute-20260101-000000-1");
    std::string error;
    CHECK(writeRunFile(world.runFiles, world.outputDirectory, "execute-20260101-000000-1", file, error, world.style), "its run file");
    Menu menu(world);
    menu.startRunScan();
    world.executor->runAll();
    CHECK(world.exits.size() == 1 && menu.laneBusy(), "adopted");
    menu.shutdown();
    world.executor->runAll();
    CHECK(world.exits.empty() && world.runFiles.files.size() == 1, "its files are for the next session");
    setLogBackend(nullptr);
}

TEST(everySessionIsReplayed) {
    // Those of PlacementScenario.h: one that is added is listed in a test of core as well.
    CHECK_EQ(actions::PlacementScript::cases().size(), 29u, "11 in IntakeExecuteActionsTests, 16 in IntakeDeleteActionsTests, 2 here");
}
