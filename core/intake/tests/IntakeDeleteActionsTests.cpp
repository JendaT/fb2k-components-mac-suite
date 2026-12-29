// Delete local copy… (IntakeDeleteActions, IntakeDeleteForm), what follows an execute run (IntakeAfterExecute) and their
// swaps (IntakeIncomeSwap), against the sessions recorded from the Mac's component: tests/PlacementScenario.h.
#include "intake/tests/ActionsMenu.h"

using namespace jl::intake;
using actions::Menu;
using actions::Texts;

TEST(sessions) {
    actions::asRecorded({"delete local copy", "delete local copy of CLI 0.5.0", "delete is checked", "delete counts the rows",
                         "gc's own list", "quit while Delete reads", "quit with Delete open", "quit while Delete swaps", "a swap before a delete leaves rows"});
}

TEST(afterRuns) {
    actions::asRecorded({"execute, swap and delete", "swap and delete after runs", "runs of an earlier session",
                         "runs of an earlier session end", "quit with everything under way", "quit during the gc after a run", "quit before the reload after a run"});
}

// The view's own spelling of a path is another one than the CLI's.
class OnWindows : public actions::PlacementScript {
public:
    using PlacementScript::PlacementScript;
    void run() {
        w_.info.cli.cli = "0.5.0";
        for (int n : {1, 2}) {
            placed(n);
            IntakeRecord &r = w_.records[n];
            r.rootPath = r.rootKey = "C:\\Income\\Folder " + std::to_string(n);
            r.placedTargetPath = "\\\\nas\\music\\" + std::to_string(n);
            r.albumartist.clear();
            r.album.clear();
        }
        w_.sidecars[1] = {{"CD 1/a.flac"}, {"low.mp3", true}};
        begin();

        g_context = "gc's list";
        click({1, 2}, "Delete");
        CHECK(said("Checking what Delete removes for 2 albums"), "the status bar");
        const char *both = R"({"code":"E_VERIFY","msg":"differs","path":"//NAS/music/2"},{"code":"E_NO_JOURNAL","msg":"none","path":"c:/Income/Folder 1"})";
        ends(1, "[]", both);
        eachHasItsError();
        pressButton(1);

        g_context = "gc's list, before the sidecars";
        w_.shareIsSlow = true;
        click({1, 2}, "Delete");
        ends(1, "[]", both);
        CHECK(!s_.sheet(), "waits for them");
        sidecarsCome();
        w_.shareIsSlow = false;
        eachHasItsError();
        pressButton(1);

        g_context = "gc's list, late";
        w_.sidecars.erase(2);
        click({1, 2}, "Delete");
        CHECK(!s_.sheet(), "waits for it");
        budget();
        wait(10000);
        CHECK(asks("C:\\Income\\Folder 1\\CD 1\\a.flac\nC:\\Income\\Folder 1\\low.mp3\n"), "from the records");
        ends(1, "[]", both);
        eachHasItsError();
        pressButton(1);

        g_context = "rows";
        w_.info.cli.cli = "0.4.0";
        inPlaylist(1, 1, 0, "CD 1\\a.flac");
        click({1}, "Delete");
        CHECK(said("Counting playlist rows for Folder 1"), "the status bar");
        CHECK(asks("[Swap, then delete]"), "a row that a swap can move");
        pressButton(1);
        inPlaylist(1, 1, 0, "low.mp3");
        click({1}, "Delete");
        CHECK(!asks("[Swap, then delete]") && asks("1 of them has no library copy"), "and one it can't");
        pressButton(1);
        w_.unreadable[1] = "cannot open";
        click({1}, "Delete");
        CHECK(asks("The file list of Folder 1 could not be read"), "no list");
        pressButton(1);
    }

private:
    bool said(const std::string &what) const {
        return std::ranges::any_of(w_.seen, [&](const std::string &line) { return line.find(what) != std::string::npos; });
    }
    void eachHasItsError() const {
        CHECK(asks("Intake's exact list for Folder 1 could not be read: Intake journal unavailable"), "the first album's, by its folder");
        CHECK(asks("Intake's exact list for Folder 2 could not be read: Verification failed: differs"), "the second's, by its library copy");
    }
    bool asks(const std::string &what) const { return s_.sheet() && s_.sheet()->asked().find(what) != std::string::npos; }
};

TEST(onWindows) {
    actions::World world(kWindows);
    world.config.cliPath = "C:\\Tools\\intake.exe";
    actions::listen(world);
    Menu menu(world);
    OnWindows(world, menu).run();
    setLogBackend(nullptr);
}

// Whatever the menu and the question let through.
TEST(guards) {
    g_context = "guards";
    actions::World world;
    actions::listen(world);
    for (int n : {1, 2, 3}) {
        world.proposed(n, "[Dub]", {});
        world.records[n].status = n == 3 ? IntakeStatus::Approved : IntakeStatus::Placed;
        world.records[n].hasPlaced = true;
        world.records[n].placedVerified = n == 1;
    }
    world.publish();
    Menu menu(world);
    menu.startRunScan();
    world.executor->runAll();
    IncomeSwap swap(menu.runs(), world.playlistsHost());
    DeleteActions remove(menu.runs(), swap, menu.deleteHost());
    ActionEntry entry;
    entry.action = IntakeAction::DeleteLocal;
    entry.enabled = true;
    for (int n : {2, 3}) entry.roots.push_back(actionRootFor(world.records[n]));
    CHECK_EQ(remove.remove(entry), "not run: no placed root with placed.verified", "none is placed and verified");
    entry.roots.push_back(actionRootFor(world.records[1]));
    CHECK_EQ(remove.remove(entry), "reading the file lists of 1 root", "only the one that is");
    world.executor->runAll();
    CHECK(menu.sheets.size() == 1 && menu.sheets[0]->asked().find("Delete the local copy of this album?") != std::string::npos, "asked for it alone");
    if (menu.sheets.empty()) return;
    const auto sheet = std::static_pointer_cast<actions::DeleteSheet>(menu.sheets[0]);
    CHECK(!sheet->form->offersSwap(), "no row, no swap");
    sheet->answered(DeleteAnswer::SwapThenDelete);
    world.executor->runAll();
    CHECK(!remove.asking() && world.processes->calls.empty(), "a swap that was not offered deletes nothing");
    setLogBackend(nullptr);
}

TEST(theQuestionChanges) {
    g_context = "form";
    DeleteForm form("title", "from the records", true);
    int changes = 0;
    form.onChange([&] { changes++; });
    form.setMessage("gc's list");
    CHECK(changes == 1 && form.message() == "gc's list" && form.title() == "title" && form.offersSwap(), "the text alone, and the view hears of it");
    form.onChange(nullptr);
    form.setMessage("later");
    CHECK_EQ(changes, 1, "a view that is gone does not");
}

// The run placed the albums, and the reload after it timed out.
class SlowReload : public actions::PlacementScript {
public:
    using PlacementScript::PlacementScript;
    void run() {
        begin();
        g_context = "the second answers";
        placing(1, true);
        CHECK(!said("no swap or delete") && w_.refreshes.empty(), "waits");
        wait(15000);
        CHECK_EQ(w_.refreshes.size(), size_t(1), "asked again");
        placed(1);
        inPlaylist(1, 2);
        loaded();
        CHECK(said("swap for 1 root (2 playlist row(s)"), "the swap runs");
        swapEnds();
        CHECK(said("runs gc | itk_00000001"), "then the delete");
        ends(0, rows({1}));
        loaded();
        CHECK(!said("Swap failed"), "nothing went wrong");

        g_context = "none answers";
        placing(2, true);
        wait(15000);
        timesOut();
        wait(44999);
        CHECK(w_.refreshes.empty(), "longer the second time");
        wait(1);
        CHECK_EQ(w_.refreshes.size(), size_t(1), "asked a third time");
        CHECK(!said("Swap failed"), "not over");
        timesOut();
        CHECK(said("Swap failed: no status after placing; swap and delete by hand"), "the status bar says so");
        CHECK(said("the reload after it did not succeed (stale: status: timed out)"), "and the console");
        wait(100000);
        CHECK(w_.refreshes.empty() && s_.laneFree(), "for good");

        g_context = "quit";
        placing(3, false);
        ownQuit();
        CHECK(said("not finished: foobar2000 quit first"), "says what is left");
        wait(100000);
        CHECK(w_.refreshes.empty(), "no more tries");
    }

private:
    void placing(int n, bool deleteToo) {
        starts({n}, deleteToo);
        ends(0, rows({n}));
        timesOut();
    }
    bool said(const std::string &what) const {
        return std::ranges::any_of(w_.seen, [&](const std::string &line) { return line.find(what) != std::string::npos; });
    }
};

TEST(slowReload) {
    actions::World world;
    actions::listen(world);
    Menu menu(world);
    SlowReload(world, menu).run();
    setLogBackend(nullptr);
}
