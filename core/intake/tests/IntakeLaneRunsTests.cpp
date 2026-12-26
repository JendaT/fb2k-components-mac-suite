// The lane's calls (IntakeLaneRuns), against the sessions recorded from the Mac's component: tests/ActionScenario.h.
#include "intake/IntakeLaneRuns.h"
#include "intake/tests/ActionScenario.h"
#include "intake/tests/RecordedCases.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

LaneRunsHost hostOf(actions::World &world, RootErrorStore &errors, jl::path::Style style) {
    LaneRunsHost host;
    host.executor = world.executor;
    host.lane = world.executor->makeLane("intake mutation", jl::Priority::UserInitiated);
    host.processes = world.processes;
    host.cli.files = filesOf({world.config.cliPath});
    host.cli.style = style;
    host.outputDirectory = world.outputDirectory;
    host.hub = &world.hub;
    host.errors = &errors;
    host.info = [&world] { return world.info; };
    host.config = [&world](CliConfig &config) { return world.mutationConfig(config); };
    host.view = [&world] { return world.view; };
    host.refresh = [&world](std::function<void(const LoaderStatus &)> finished) { world.refresh(std::move(finished)); };
    host.scanWanted = [&world](std::uint64_t) { return world.scanWanted; };
    host.muteGc = [&world](const std::vector<std::string> &rootPaths) { return world.mute(rootPaths); };
    host.unmuteGc = [&world](std::uint64_t mute) { world.unmute(mute); };
    host.stuckTagWrite = [&world] { return world.stuckTagWrite; };
    host.liveRunIds = [] { return std::vector<std::string>(); };
    host.followUps = [] { return false; };
    host.asking = [] { return false; };
    host.ended = [](std::uint64_t) {};
    return host;
}

// The component's menu, as far as these sessions click it.
struct Menu final : actions::Subject {
    actions::World &world;
    RootErrorStore store{RootErrorStore::Clock::now};
    LaneRuns runs;
    ActionTable table;
    bool scanned = false;

    explicit Menu(actions::World &w, jl::path::Style style = jl::path::Style::Posix) : world(w), runs(hostOf(w, store, style)) {}

    void startRunScan() override {
        if (!std::exchange(scanned, true)) world.executor->postMain([this] { runs.runScanDone(); });
    }
    ActionTable menu(const std::vector<int> &roots) override {
        table = {};
        if (runs.stopped()) return table;
        std::vector<const IntakeRecord *> rows;
        for (int n : roots) {
            const IntakeRecord *r = world.view->snapshot().recordForId(world.records.at(n).id);
            if (!world.view->rendersNothing()) rows.push_back(r);
        }
        table = buildActionTable(selectionRoots(rows), runs.context(world.view.get()), menuActions());
        logDebug("menu: " + std::to_string(table.entries.size()) + " item(s) for " + rootCountText(roots.size()) + " in " +
                 std::to_string(roots.size()) + " row(s)");
        return table;
    }
    std::string chosen(const ActionEntry &entry) {
        if (entry.action == IntakeAction::Refresh) {
            logInfo("refresh requested");
            if (const size_t n = store.clearTimeouts(); n > 0) {
                logInfo("refresh: cleared " + std::to_string(n) + (n == 1 ? " timeout tooltip" : " timeout tooltips"));
            }
            world.say("reload, the version too");
            world.refreshes.push_back(nullptr);
            return "refresh requested";
        }
        if (!entry.enabled) return "not run: the item is disabled";
        const std::string first = entry.action == IntakeAction::DeleteLocal ? "no confirmation (confirm_gc 0); gc: " : "";
        return first + runs.run(entry, std::string());
    }
    void click(size_t item) override {
        if (runs.stopped() || item >= table.entries.size()) return;
        const ActionEntry entry = table.entries[item];
        logDebug("menu: " + entry.title + ": " + chosen(entry));
    }
    RootErrorStore &errors() override { return store; }
    bool laneBusy() override { return runs.lane().busy(); }
    bool laneFree() override { return runs.laneFree(); }
    std::string whyNotStartable() override { return runs.whyNotStartable(); }
    std::string whyNoBootstrap() override { return runs.whyNoBootstrap(); }
    void afterRunScan(std::function<void()> fn) override { runs.afterRunScan(std::move(fn)); }
    AutoScanStart startAutoScan(const AutoScanJob &job, AutoScanDone done) override { return runs.startAutoScan(job, std::move(done)); }
    std::uint64_t acquireTagWriteLane() override { return runs.acquireTagWriteLane(); }
    std::uint64_t acquireSetupLane(LaneHolder holder, std::string &why) override { return runs.acquireSetupLane(holder, why); }
    void releaseLane(std::uint64_t token) override { runs.releaseLane(token); }
    void setSetupHold(bool on) override { runs.setSetupHold(on); }
    void tooltip(int root, const std::string &text) override { runs.setRootTooltip(actions::id(root), text, IntakeStatus::Unknown, false); }
    std::shared_ptr<actions::Sheet> sheet() override { return nullptr; }
    void shutdown() override {
        runs.stop();
        world.hub.clear();
        table = {};
        runs.dropChain();
    }
};

} // namespace

TEST(sessions) {
    for (const char *name : {"before the run scan", "single calls", "assign, then propose", "propose in chunks", "chunks that wait",
                             "chunks that stop", "auto-scan", "auto-scan of CLI 0.5.0", "who holds the lane", "gc", "reject at once",
                             "quit during a call", "quit during an assign", "quit during a chunk", "quit between chunks",
                             "quit during a scan", "quit during a scan's propose"}) {
        g_context = name;
        actions::World world;
        actions::listen(world);
        Menu menu(world);
        actions::Script(world, menu).run(name);
        setLogBackend(nullptr);
        actions::compare(actions::record(world), recorded::readFile(std::string(JL_FIXTURES) + "/actions/" + actions::fileName(name)));
    }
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
