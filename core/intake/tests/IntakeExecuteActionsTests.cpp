// Execute placement…, Resume and the runs of an earlier session (IntakeExecuteActions, IntakeExecuteForm), against the
// sessions recorded from the Mac's component: tests/PlacementScenario.h.
#include "intake/tests/ActionsMenu.h"

using namespace jl::intake;
using actions::Menu;
using actions::Texts;

TEST(sessions) {
    actions::asRecorded({"no execute", "how runs end", "no folder for run files", "a folder that can't be read", "quit during a dry run",
                         "quit with Execute open", "quit during a run", "quit during the run scan", "execute is checked",
                         "runs of an earlier session without paths", "quit as an adopted run ends"});
}

TEST(theTicks) {
    g_context = "form";
    ExecuteForm form(planUnchecked({ActionRoot()}), true, kPosix);
    CHECK(form.boxes().swapOn && form.boxes().deleteEnabled && !form.boxes().deleteOn, "the delete starts unticked");
    CHECK(form.choice().recorded && form.choice().swap && !form.choice().deleteLocal, "the swap alone");
    form.tickDelete(true);
    form.tickSwap(false);
    CHECK(!form.boxes().deleteEnabled && !form.boxes().deleteOn, "no delete without the swap");
    form.tickDelete(true);
    CHECK(form.choice().recorded && !form.choice().swap && !form.choice().deleteLocal, "neither is chosen");
    form.tickDelete(false);
    form.tickSwap(true);
    CHECK(form.choice().swap && form.choice().deleteLocal, "a tick that can't be clicked stays");
}

// The CLI spells paths with the other slash and the drive in the other case; the run files are on a drive.
class OnWindows : public actions::PlacementScript {
public:
    using PlacementScript::PlacementScript;
    void run() {
        for (int n : actions::range(1, 4)) {
            approved(n);
            IntakeRecord &r = w_.records[n];
            r.rootPath = r.rootKey = "C:\\Income\\Folder " + std::to_string(n);
            r.proposal.targetPath = "\\\\nas\\music\\[Dub]\\" + std::to_string(n);
            r.albumartist.clear();
            r.album.clear();
        }
        w_.live = {90};
        left("execute-20260101-000000-1", {4}, 90, reply({4}));
        begin();
        g_context = "a run left";
        CHECK_EQ(w_.exits.size(), size_t(1), "its end is waited for");
        CHECK(!s_.laneFree(), "and the lane is its");
        exited(90);
        CHECK(w_.runFiles.files.empty() && said("execute: done for 1 root"), "its output is read, its files are deleted");
        loaded();

        g_context = "the dry run";
        click({1, 2, 3}, "Execute");
        CHECK(said("Checking placement of 3 albums"), "the status bar");
        ends(1, "[" + placeable(1) + "," + placeable(3) + "]", R"({"code":"E_TARGET_EXISTS","msg":"no way","path":"c:/Income/Folder 2"})");
        CHECK(s_.errors().errorFor(actions::id(1)).empty() && !s_.errors().errorFor(actions::id(2)).empty(), "the error is its root's");
        CHECK(said("excluded: Folder 2: "), "in the log line too");
        const std::string asked = s_.sheet() ? s_.sheet()->asked() : std::string();
        CHECK(asked.find("    Folder 1 ") != std::string::npos && asked.find("\nFolder 3 ") != std::string::npos, "an album goes by its folder");
        CHECK(asked.find("Excluded:\nFolder 2: ") != std::string::npos, "one left out too");
        loaded();

        g_context = "the run";
        pressButton(0);
        CHECK(!said("left out"), "the same target in the CLI's spelling is no change");
        CHECK(said("Placing 2 albums"), "the status bar");
        CHECK(w_.processes->calls.back().spec.stderrToDevNull, "nothing keeps its stderr, which could grow without end");
        const std::string file = "C:\\cache\\execute-20241004-000000-000.run";
        CHECK(w_.runFiles.files.contains(file), "the run file");
        CHECK(!w_.runFiles.files.empty() && w_.runFiles.files.begin()->second.find("\"pid\"") == std::string::npos, "without a pid before the start");
        spawned();
        CHECK(w_.runFiles.files.contains(file) && w_.runFiles.files.at(file).find("\"pid\":4321") != std::string::npos, "and with it");
        ends(1, rows({1}), R"({"code":"E_IO","msg":"disk full","path":"//NAS/music/[Dub]/3"})");
        CHECK(s_.errors().errorFor(actions::id(1)).empty(), "no error on the album placed");
        CHECK(s_.errors().errorFor(actions::id(3)).find("disk full") != std::string::npos, "one on the album whose target failed");
        CHECK(w_.runFiles.files.empty(), "the files are deleted");
        loaded();

        g_context = "one album";
        click({1}, "Execute");
        CHECK(said("Checking placement of Folder 1"), "by its folder");
        ends(0, "[" + placeable(1) + "]");
        pressButton(0);
        CHECK(said("Placing Folder 1"), "by its folder, while it runs");
        w_.runFiles.files.clear();
        cannotStart();
        CHECK(w_.runFiles.files.empty(), "nothing is left");
        loaded();
        click({1}, "Execute");
        ends(0, "[" + placeable(1) + "]");
        w_.config.baseEnvironment.reset();
        pressButton(0);
        CHECK(w_.runFiles.files.empty(), "nor of a run that was not even tried");
    }

private:
    static std::string placeable(int n) {
        return "{\"id\":\"" + actions::id(n) + "\",\"target_path\":\"//nas/music/[Dub]/" + std::to_string(n) + "\"}";
    }
    bool said(const std::string &text) const {
        return std::ranges::any_of(w_.seen, [&](const std::string &line) { return line.find(text) != std::string::npos; });
    }
};

TEST(onWindows) {
    actions::World world(kWindows);
    world.config.cliPath = "C:\\Tools\\intake.exe";
    actions::listen(world);
    Menu menu(world);
    OnWindows(world, menu).run();
    setLogBackend(nullptr);
}
