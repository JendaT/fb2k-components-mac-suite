//
//  IntakeActionsTests.mm
//  foo_jl_intake_mac
//
//  The actions (src/Integration/IntakeActions.mm) as the menu, the auto-scan
//  and the setup use them: for each the questions, the CLI's calls, refusals
//  and messages in their order, against the recorded sessions of
//  core/intake/tests/ActionScenario.h. Their state lasts for the program, so
//  each session is one: this program starts itself again with ACTIONS_SESSION.
//
// TEST_DEPS: src/Integration/IntakeActions.mm
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdk -include @PROJECT@/Tests/FakeSdk/Dispatch.h
// TEST_FRAMEWORKS: AppKit
//

#include "ActionsHost.h"

#include <mach-o/dyld.h>
#include <spawn.h>
#include <sys/wait.h>

#include <algorithm>
#include <fstream>
#include <iterator>

extern char **environ;

actions::World &world() {
    static auto *only = new actions::World;
    return *only;
}

// --- the queue's side ---

void fakeAsync(dispatch_queue_t queue, dispatch_block_t block) {
    static auto *lanes = new std::map<void *, std::shared_ptr<jl::Lane>>;
    if (queue == dispatch_get_main_queue()) return world().executor->postMain([block] { block(); });
    std::shared_ptr<jl::Lane> &lane = (*lanes)[(__bridge void *)queue];
    if (!lane) lane = world().executor->makeLane("queue", jl::Priority::UserInitiated);
    lane->post([block] { block(); });
}
std::function<void()> g_beforeRunLoop;  // what happens before the main run loop's next callout
void fakeRunLoopBlock(dispatch_block_t block) {
    world().executor->postMain([block] {
        if (g_beforeRunLoop) std::exchange(g_beforeRunLoop, nullptr)();
        block();
    });
}
void fakeAfter(dispatch_time_t nanoseconds, dispatch_block_t block) {
    static auto *timers = new std::vector<jl::TimerToken>;
    timers->push_back(world().executor->after(jl::Millis(nanoseconds / NSEC_PER_MSEC), [block] { block(); }));
}

namespace intake JL_HIDDEN {

struct ProcessRunner::Impl {};
ProcessRunner::ProcessRunner(ProcessSignalSender) {}
ProcessRunner::~ProcessRunner() = default;
uint64_t ProcessRunner::start(ProcessSpec spec, std::shared_ptr<jl::Lane> callbacks, ProcessSpawnHandler onSpawn,
                              ProcessBudgetHandler onBudget, ProcessCompletion onComplete) {
    return world().processes->start(std::move(spec), std::move(callbacks), std::move(onSpawn), std::move(onBudget), std::move(onComplete));
}
size_t ProcessRunner::cancelReadLane() { return world().processes->cancelReadLane(); }
size_t ProcessRunner::closeReadLane() { return world().processes->closeReadLane(); }
size_t ProcessRunner::runningCount() const { return world().processes->runningCount(); }

const CliHost &cliHostOnMac() {
    static const auto *host = [] {
        auto *h = new CliHost;
        h->files = filesOf({"/opt/intake"});
        h->style = jl::path::Style::Posix;
        return h;
    }();
    return *host;
}

} // namespace intake

namespace {

std::string folder() {
    const std::string here = __FILE__;
    return here.substr(0, here.rfind('/')) + "/";
}
std::string contents(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

// This program again, for one session; what it wrote.
std::string ownProcess(const std::string &session) {
    char self[4096];
    uint32_t size = sizeof self;
    if (_NSGetExecutablePath(self, &size) != 0) return {};
    const std::string out = std::string(self) + "." + std::to_string(getpid()) + ".txt";
    std::vector<std::string> variables = {"ACTIONS_SESSION=" + session, "ACTIONS_OUT=" + out};
    std::vector<char *> environment;
    for (std::string &v : variables) environment.push_back(v.data());
    for (char **v = environ; *v != nullptr; v++) environment.push_back(*v);
    environment.push_back(nullptr);
    char *arguments[] = {self, nullptr};
    pid_t pid = 0;
    int status = -1;
    if (posix_spawn(&pid, self, nullptr, nullptr, arguments, environment.data()) != 0) return {};
    waitpid(pid, &status, 0);
    CHECK_EQ(status, 0, "the session's program");
    const std::string text = contents(out);
    unlink(out.c_str());
    return text;
}

void isAsRecorded(const std::string &is, const std::string &file) {
    if (std::getenv("INTAKE_RECORD") != nullptr) std::ofstream(file, std::ios::binary) << is;
    const std::string was = contents(file);
    CHECK(was.size() > 100, "the recorded session is there");
    const size_t at = static_cast<size_t>(std::ranges::mismatch(is, was).in1 - is.begin());
    const size_t line = is.rfind('\n', at == 0 ? 0 : at - 1) + 1;
    CHECK_EQ(is.substr(line, is == was ? 0 : 300), was.substr(line, is == was ? 0 : 300), "as recorded, from the first line that differs");
}

using namespace jl::intake;

// Sessions with what only this program has: a run of `execute`, the swap and delete after it, Delete's own question, the
// alerts without a window, and on_quit with all of it under way.
class HostScript : public actions::Script {
public:
    using actions::Script::Script;
    struct Case {
        const char *name;
        void (HostScript::*run)();
    };
    static const std::vector<Case> &cases() {
        static const std::vector<Case> all = {
            {"execute, swap and delete", &HostScript::executes},
            {"no execute", &HostScript::executeFails},
            {"runs of an earlier session", &HostScript::leftovers},
            {"delete local copy", &HostScript::deletes},
            {"delete local copy of CLI 0.5.0", &HostScript::deletesOfCli05},
            {"without a window", &HostScript::appModal},
            {"quit before an alert without a window", &HostScript::quitBeforeModal},
            {"quit with everything under way", &HostScript::quits},
        };
        return all;
    }
    void runCase(const std::string &name) {
        for (const Case &c : cases()) {
            if (c.name != name) continue;
            (this->*c.run)();
            parts();
        }
    }

private:
    void parts() {
        w_.say("the others: " + std::exchange(host::g_parts, {}));
    }
    void files() {
        std::string line = "run files:";
        for (const auto &[path, text] : host::runFiles().files) line += " " + path;
        w_.say(line);
    }
    void approved(int n) {
        w_.proposed(n, "[Dub]", {});
        w_.records[n].status = IntakeStatus::Approved;
    }
    void placed(int n) {
        IntakeRecord &r = w_.album(n, IntakeStatus::Placed);
        r.hasPlaced = r.placedVerified = true;
        r.placedTargetPath = "/Library/" + std::to_string(n);
    }
    // The alert of execute or delete: its text, its buttons, its checkboxes.
    void showAlert() {
        if (host::g_alerts.empty()) return w_.say("no sheet");
        NSAlert *alert = host::g_alerts.back().alert;
        std::string out = "sheet:\n    " + host::text(alert.messageText) + "\n    " + host::text(alert.informativeText) + "\n    buttons:";
        for (NSButton *b in alert.buttons) out += " [" + host::text(b.title) + "]";
        for (NSView *v in alert.accessoryView.subviews) {
            NSButton *b = (NSButton *)v;
            out += std::string("\n    ") + (b.state == NSControlStateValueOn ? "[x] " : "[ ] ") + host::text(b.title) + (b.enabled ? "" : " -");
        }
        w_.say(out);
    }
    void tick(size_t box) {
        [(NSButton *)host::g_alerts.back().alert.accessoryView.subviews[box] performClick:nil];
    }
    void pressButton(size_t index) {
        NSButton *b = host::g_alerts.back().alert.buttons[index];
        w_.say("the button " + host::text(b.title));
        [b sendAction:b.action to:b.target];
        settle();
    }
    void spawned() {
        w_.processes->spawn(running());
        settle();
    }
    void swapEnds() {
        w_.say("the swap ends");
        std::exchange(host::g_swapEnds, nullptr)();
        settle();
    }
    static std::string dryRun(int n) { return "[{\"id\":\"" + actions::id(n) + "\",\"target_path\":\"/Library/[Dub]/" + std::to_string(n) + "\",\"files\":2}]"; }

    void executes() {
        for (int n : {1, 2}) approved(n);
        for (int n : actions::range(11, 19)) w_.album(n, IntakeStatus::Resolved);
        w_.stored["execute_swap_after"] = "0";
        begin();
        step("the question");
        click({1}, "Execute");
        click({1}, "Execute");
        ends(0, dryRun(1));
        showAlert();
        click({2}, "Execute");
        tick(0);
        tick(1);
        showAlert();
        pressButton(0);
        files();
        spawned();
        showMenu({1, 2});
        step("the run ends while many albums wait to be proposed");
        ends(0, rows({1}));
        click(actions::range(11, 16), "Propose");
        host::g_incomeRows = 3;
        placed(1);
        loaded();
        wait(2000);
        swapEnds();
        files();
        ends(0, rows({1}));
        wait(2000);
        loaded();
        ends(0, rows({11, 12, 13, 14}));
        loaded();
        ends(0, rows({15, 16}));
        loaded();
        step("the delete finds the lane taken");
        approved(1);
        w_.publish();
        click({1}, "Execute");
        ends(0, dryRun(1));
        tick(1);
        pressButton(0);
        spawned();
        ends(0, rows({1}));
        placed(1);
        host::g_incomeRows = 1;
        loaded();
        std::string why;
        const std::uint64_t lane = s_.acquireSetupLane(LaneHolder::Mutating, why);
        swapEnds();
        s_.releaseLane(lane);
        loaded();
        step("the reload after it fails");
        approved(1);
        w_.publish();
        click({1}, "Execute");
        ends(0, dryRun(1));
        pressButton(0);
        spawned();
        ends(0, rows({1}));
        loaded(LoaderState::Stale, "no answer");
        step("resume");
        w_.album(3, IntakeStatus::Placing);
        w_.publish();
        click({3}, "Resume");
        spawned();
        ends(1, "[]", error("E_IO", 3));
        loaded();
    }
    void executeFails() {
        for (int n : {1, 2}) approved(n);
        begin();
        step("cancelled");
        click({1}, "Execute");
        ends(0, dryRun(1));
        pressButton(1);
        step("a late dry run");
        click({1, 2}, "Execute");
        budget();
        showAlert();
        ends(0, dryRun(1));
        w_.album(1, IntakeStatus::Resolved);
        w_.album(2, IntakeStatus::Resolved);
        w_.publish();
        pressButton(0);
        step("none can be placed");
        for (int n : {1, 2}) approved(n);
        w_.publish();
        click({1, 2}, "Execute");
        ends(2, "null", error("E_TARGET_EXISTS", 1) + "," + error("E_TARGET_EXISTS", 2));
        loaded();
        step("refused");
        w_.records[1].id = "itk_bad";
        w_.publish();
        click({1}, "Execute");
        approved(1);
        w_.publish();
        step("no run file");
        click({1}, "Execute");
        ends(0, dryRun(1));
        host::runFiles().writeError = "disk full";
        pressButton(0);
    }
    void leftovers() {
        for (int n : {1, 2}) approved(n);
        const auto left = [](const std::string &stem, int n, int pid) {
            RunFile file;
            file.command = CliCommand::Execute;
            file.pid = pid;
            file.start.seconds = 5;
            file.ids = {actions::id(n)};
            file.rootPaths = {"/Income/" + std::to_string(n)};
            file.output = runOutputName(stem);
            file.followUps.recorded = file.followUps.swap = file.followUps.deleteLocal = true;
            std::string error;
            jl::intake::writeRunFile(host::runFiles(), "/cache", stem, file, error);
            host::runFiles().put(file.output, "{\"ok\":true,\"data\":" + rows({n}) + ",\"errors\":[]}");
        };
        left("execute-20260101-000000-1", 1, 99);
        left("execute-20260101-000000-2", 2, 98);
        begin();
        files();
        showMenu({1});
        placed(2);
        host::g_incomeRows = 1;
        loaded();
        ownQuit();
        files();
        swapEnds();
    }
    void deletes() {
        for (int n : {1, 2}) placed(n);
        begin();
        step("cancelled");
        click({1, 2}, "Delete");
        showAlert();
        click({1}, "Delete");
        pressButton(1);
        step("deleted");
        click({1}, "Delete");
        pressButton(0);
        ends(0, rows({1}));
        loaded();
        step("swap, then delete");
        host::g_incomeRows = 2;
        click({1}, "Delete");
        showAlert();
        pressButton(2);
        swapEnds();
        ends(0, rows({1}));
        loaded();
        step("the lane is taken meanwhile");
        click({1}, "Delete");
        const std::uint64_t lane = s_.acquireTagWriteLane();
        pressButton(0);
        s_.releaseLane(lane);
        settle();
    }
    void deletesOfCli05() {
        w_.info.cli.cli = "0.5.0";
        for (int n : {1, 2}) placed(n);
        begin();
        step("gc's list comes first");
        click({1}, "Delete");
        ends(0, rows({1}));
        showAlert();
        pressButton(1);
        step("it comes late");
        click({1}, "Delete");
        scan(job("web"));
        budget();
        wait(10000);
        showAlert();
        pressButton(0);
        ends(0, rows({1}));
        ends(0, rows({1}));
        loaded();
        step("it can't be started");
        w_.config.baseEnvironment.reset();
        click({1}, "Delete");
        pressButton(1);
        w_.config.baseEnvironment = actions::Texts{};
        w_.records[2].id = "itk_bad";
        w_.publish();
        click({2}, "Delete");
        pressButton(1);
        step("quit while it runs");
        click({1}, "Delete");
        ownQuit();
        ends(0, rows({1}));
    }
    void appModal() {
        albumsToAssign();
        begin();
        host::g_window = nil;
        host::g_modal = ^NSModalResponse(NSAlert *alert) {
            host::AlertSheet sheet(alert);
            world().say("app-modal:\n" + sheet.shown());
            if (sheet.table != nil) sheet.type("dub");
            return NSAlertFirstButtonReturn;
        };
        click({1}, "Reject");
        ends(0, rows({1}));
        loaded();
        click({3}, "Assign to other");
        ends(0, collections_);
        ends(0, rows({3}));
    }
    void quitBeforeModal() {
        albumsToAssign();
        begin();
        host::g_window = nil;
        host::g_modal = ^NSModalResponse(NSAlert *) {
            world().say("NOT AFTER QUIT");
            return NSAlertFirstButtonReturn;
        };
        click({1}, "Assign to other");
        g_beforeRunLoop = [this] {
            w_.say("quit");
            s_.shutdown();
        };
        ends(0, collections_);
    }
    void quits() {
        for (int n : {1, 2}) approved(n);
        placed(3);
        for (int n : actions::range(11, 19)) w_.album(n, IntakeStatus::Resolved);
        begin();
        click({1}, "Execute");
        ends(0, dryRun(1));
        tick(0);
        tick(0);
        tick(1);
        pressButton(0);
        spawned();
        ends(0, rows({1}));
        click(actions::range(11, 19), "Propose");
        click({2}, "Reject");
        ownQuit();
        parts();
        press(true);
        loaded();
        wait(5000);
    }
};

} // namespace

TEST(sessions) {
    const char *session = std::getenv("ACTIONS_SESSION");
    if (session == nullptr) {
        for (const auto &named : actions::Script::sessions()) {
            g_context = named.name;
            isAsRecorded(ownProcess(named.name), folder() + "../../../core/intake/tests/fixtures/actions/" + actions::fileName(named.name));
        }
        for (const auto &named : HostScript::cases()) {
            g_context = named.name;
            isAsRecorded(ownProcess(named.name), folder() + "fixtures/actions/" + actions::fileName(named.name));
        }
        return;
    }
    g_context = session;
    @autoreleasepool {
        actions::listen(world());
        host::prepare();
        host::Actions subject;
        HostScript script(world(), subject);
        try {
            script.run(session);
            script.runCase(session);
        } catch (const std::exception &e) {
            CHECK(false, e.what());
        }
        jl::intake::setLogBackend(nullptr);
        std::ofstream(std::getenv("ACTIONS_OUT"), std::ios::binary) << actions::joined(world().seen, "\n") + "\n";
        CHECK(!world().seen.empty(), "something was seen");
    }
}
