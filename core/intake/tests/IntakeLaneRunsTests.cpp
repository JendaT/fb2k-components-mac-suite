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
    actions::World world;
    world.config.cliPath = "C:\\Tools\\intake.exe";
    actions::listen(world);
    Menu menu(world, jl::path::Style::Windows);
    WindowsPaths(world, menu).run();
    setLogBackend(nullptr);
}
