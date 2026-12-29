// The lane's calls (IntakeLaneRuns), against the sessions recorded from the Mac's component: tests/ActionScenario.h.
#include "intake/tests/ActionsMenu.h"

using namespace jl::intake;
using actions::Menu;

TEST(sessions) {
    actions::asRecorded({"before the run scan", "single calls", "assign, then propose", "propose in chunks", "chunks that wait",
                         "chunks that stop", "auto-scan", "auto-scan of CLI 0.5.0", "who holds the lane", "gc", "reject at once",
                         "quit during a call", "quit during an assign", "quit during a chunk", "quit between chunks",
                         "quit during a scan", "quit during a scan's propose"});
}

// The CLI may spell a path in another way than the view: with the other slash, or the drive in the other case.
class WindowsPaths : public actions::Script {
public:
    WindowsPaths(actions::World &world, Menu &menu) : Script(world, menu), menu_(menu) {}
    void run() {
        for (int n : actions::range(1, 6)) {
            IntakeRecord &r = w_.album(n, IntakeStatus::Resolved);
            r.rootPath = r.rootKey = "C:\\Income\\" + std::to_string(n);
        }
        begin();
        const std::string locked = R"({"code":"E_LOCKED","msg":"no way","path":"c:/Income/)";
        g_context = "a call";
        click({1, 2}, "Propose");
        ends(1, rows({2}), locked + "1\"}");
        CHECK_EQ(menu_.store.errorFor(actions::id(1)), std::string("propose: Album busy: no way"), "the error is its root's");
        loaded();
        g_context = "a chunk";
        click(actions::range(1, 6), "Propose");
        loaded();
        ends(1, rows({1, 2, 3}), locked + "4\"}");
        CHECK_EQ(menu_.store.errorFor(actions::id(4)), std::string("propose: Album busy: no way"), "the error is its root's");
        loaded();
        ends(0, rows({5, 6}));
        loaded();

        g_context = "auto-scan";
        w_.info.cli.cli = "0.5.0";
        AutoScanJob j = job("web");
        j.income.path = "C:\\Income";
        j.deferredBefore = autoScanDeferredKeys({"C:\\Income\\a.zip"}, jl::path::Style::Windows);
        scan(j);
        ends(0, R"([{"written":[{"id":"itk_00000009","root_path":"c:/Income/","status":"resolved"}],"kept":[],"deferred":["c:/Income/a.zip"]}])");
        CHECK(said("itk_00000009 (the income folder itself)"), "the folder itself is not proposed");
        CHECK(!said("scanning again"), "the same archive left is no progress");
        CHECK_EQ(w_.processes->runningCount(), size_t(0), "no propose follows");
    }

private:
    bool said(const std::string &text) const {
        return std::ranges::any_of(w_.seen, [&](const std::string &line) { return line.find(text) != std::string::npos; });
    }
    Menu &menu_;
};

TEST(windowsPaths) {
    actions::World world(kWindows);
    world.config.cliPath = "C:\\Tools\\intake.exe";
    actions::listen(world);
    Menu menu(world);
    WindowsPaths(world, menu).run();
    setLogBackend(nullptr);
}

// An album without tags goes by its folder's name, in the status bar and in both questions.
class FolderNames : public actions::Script {
public:
    using Script::Script;
    void run() {
        for (int n : {1, 2}) {
            IntakeRecord &r = w_.album(n, IntakeStatus::Resolved);
            r.rootPath = r.rootKey = n == 1 ? "C:\\Income\\Loose Tracks" : "\\\\nas\\music\\On a Share";
            r.albumartist.clear();
            r.album.clear();
        }
        begin();
        g_context = "status bar";
        click({1}, "Propose");
        CHECK(shows("Proposing Loose Tracks"), "a drive's folder");
        ends(0, rows({1}));
        loaded();
        click({2}, "Propose");
        CHECK(shows("Proposing On a Share"), "a share's folder");
        ends(0, rows({2}));
        loaded();
        CHECK_EQ(w_.hub.labelFor(actions::id(1)), std::string("Loose Tracks"), "of a record");
        CHECK_EQ(w_.hub.labelFor("gone", "C:\\Income\\Gone\\"), std::string("Gone"), "of a path alone");

        g_context = "questions";
        click({1, 2}, "Reject");
        CHECK(asks("\n    Loose Tracks\nOn a Share\n"), "Reject");
        press(false);
        click({1, 2}, "Assign to other");
        ends(0, collections_);
        CHECK(asks("\n    Loose Tracks\nOn a Share\n"), "the picker");
        press(false);

        g_context = "a run";
        w_.records[1].status = IntakeStatus::Placing;
        w_.records[2].status = IntakeStatus::Placed;
        w_.publish();
        w_.hub.beginRun("run", CliCommand::Execute, {actions::id(1), actions::id(2)}, "");
        CHECK(shows("Placing 1/2: Loose Tracks"), "the album placing now");
    }

private:
    bool shows(const std::string &text) const {
        const auto line = w_.hub.model().line(w_.hub.nowMs());
        return line && line->text.starts_with(text);
    }
    bool asks(const std::string &text) const { return s_.sheet() && s_.sheet()->shown().find(text) != std::string::npos; }
};

TEST(foldersOnWindows) {
    actions::World world(kWindows);
    world.config.cliPath = "C:\\Tools\\intake.exe";
    actions::listen(world);
    Menu menu(world);
    FolderNames(world, menu).run();
    setLogBackend(nullptr);
}

// gc names the library copy that differs, not the income folder.
class FailedDelete : public actions::Script {
public:
    using Script::Script;
    void run() {
        w_.info.confirmGc = false;
        for (int n : {1, 2}) {
            IntakeRecord &r = w_.album(n, IntakeStatus::Placed);
            r.hasPlaced = r.placedVerified = true;
            r.placedTargetPath = "/Library/" + std::to_string(n);
        }
        begin();
        click({1, 2}, "Delete local copy");
        ends(2, "null", R"({"code":"E_VERIFY","msg":"differs","path":"/Library/2"})");
        CHECK_EQ(s_.errors().errorFor(actions::id(1)), std::string(), "no error on the other album");
        CHECK(s_.errors().errorFor(actions::id(2)).find("differs") != std::string::npos, "one on the album named");
    }
};

TEST(failedDelete) {
    actions::World world;
    actions::listen(world);
    Menu menu(world);
    FailedDelete(world, menu).run();
    setLogBackend(nullptr);
}

// Which calls LaneRunsHost::ended is told of.
class Endings : public actions::Script {
public:
    Endings(actions::World &world, Menu &menu) : Script(world, menu), menu_(menu) {}
    void run() {
        albumsToAssign();
        w_.proposed(11, "[Dub]", {"[Dub]", "[Ambient]"});
        w_.records[11].status = IntakeStatus::Resolved;
        w_.proposed(9, "[Dub]", {"[Dub]", "[Ambient]"});
        w_.records[9].id = "itk_bad";
        for (int n : actions::range(21, 25)) w_.album(n, IntakeStatus::Resolved);
        begin();
        click({3}, "Propose");
        CHECK_EQ(menu_.ended, 0, "it runs");
        ends(0, rows({3}));
        CHECK_EQ(told(), 1, "one call");
        click({1}, "Assign to [Ambient]");
        ends(0, rows({1}));
        CHECK_EQ(told(), 0, "an assign with nothing to propose");
        click({11}, "Assign to [Ambient]");
        ends(0, rows({11}));
        CHECK_EQ(told(), 0, "an assign before its propose");
        ends(0, rows({11}));
        CHECK_EQ(told(), 1, "its propose");
        w_.config.baseEnvironment.reset();
        click({3}, "Propose");
        CHECK_EQ(told(), 1, "no CLI to start");
        click({1}, "Assign to [Ambient]");
        CHECK_EQ(told(), 0, "none for the assign");
        w_.config.baseEnvironment = actions::Texts{};
        click({9}, "Assign to [Ambient]");
        CHECK_EQ(told(), 1, "an assign refused");
        loaded();
        click(actions::range(21, 25), "Propose");
        loaded();
        ends(0, rows({21, 22, 23, 24}));
        loaded();
        ends(0, rows({25}));
        loaded();
        CHECK_EQ(told(), 0, "chunks");
        click({3}, "Propose");
        ownQuit();
        ends(0, rows({3}));
        CHECK_EQ(told(), 0, "after stop()");
    }

private:
    int told() { return std::exchange(menu_.ended, 0); }
    Menu &menu_;
};

TEST(endings) {
    actions::World world;
    actions::listen(world);
    Menu menu(world);
    Endings(world, menu).run();
    setLogBackend(nullptr);
}

// A reload between two chunks that timed out says nothing about the albums.
class SlowReloads : public actions::Script {
public:
    using Script::Script;
    void run() {
        using actions::range;
        for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
        begin();
        g_context = "one is slow";
        click(range(1, 9), "Propose");
        loaded();
        ends(0, rows(range(1, 4)));
        timesOut();
        CHECK(!s_.laneBusy(), "the chain waits, without the lane");
        wait(14999);
        CHECK(w_.refreshes.empty(), "not yet");
        wait(1);
        CHECK_EQ(w_.refreshes.size(), size_t(1), "asked again after 15 s");
        timesOut();
        wait(44999);
        CHECK(w_.refreshes.empty(), "longer the second time");
        wait(1);
        CHECK_EQ(w_.refreshes.size(), size_t(1), "45 s");
        loaded();
        CHECK_EQ(calls(), size_t(2), "the next chunk runs");

        g_context = "three in a row";
        ends(0, rows(range(5, 8)));
        timesOut();
        wait(15000);
        timesOut();
        wait(45000);
        CHECK(!said("propose: stopped"), "counted anew after a good one");
        timesOut();
        CHECK(said("propose: stopped after chunk 2 of 3 (the status reload failed (stale: status: timed out))"), "end the chain");
        wait(100000);
        CHECK(w_.refreshes.empty() && calls() == 2 && s_.laneFree(), "for good");

        g_context = "roots join while it waits";
        click(range(1, 5), "Propose");
        timesOut();
        wait(5000);
        click(range(1, 6), "Propose");
        CHECK_EQ(w_.refreshes.size(), size_t(1), "they ask at once");
        wait(20000);
        CHECK_EQ(w_.refreshes.size(), size_t(1), "in place of the next try");
        loaded();
        CHECK_EQ(calls(), size_t(3), "one chunk");
        ends(0, rows(range(1, 4)));
        loaded();
        ends(0, rows({5, 6}));
        loaded();

        g_context = "inert";
        const size_t before = calls();
        click(range(1, 5), "Propose");
        timesOut(LoaderState::Inert);
        wait(100000);
        CHECK(w_.refreshes.empty() && calls() == before && s_.laneFree(), "is not asked again");

        g_context = "quit";
        click(range(1, 5), "Propose");
        timesOut();
        ownQuit();
        wait(100000);
        CHECK(w_.refreshes.empty() && calls() == before, "no more tries");
    }

private:
    size_t calls() const { return w_.processes->calls.size(); }
    bool said(const std::string &text) const {
        return std::ranges::any_of(w_.seen, [&](const std::string &line) { return line.find(text) != std::string::npos; });
    }
};

TEST(slowReloads) {
    actions::World world;
    actions::listen(world);
    Menu menu(world);
    SlowReloads(world, menu).run();
    setLogBackend(nullptr);
}
