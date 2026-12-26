//
//  IntakeActionsTests.mm
//  foo_jl_intake_mac
//
//  The actions (src/Integration/IntakeActions.mm) as the menu, the auto-scan
//  and the setup use them: for each the questions, the CLI's calls, refusals
//  and messages in their order, against the recorded sessions of
//  core/intake/tests/ActionScenario.h and PlacementScenario.h. Their state lasts for the program, so
//  each session is one: this program starts itself again with ACTIONS_SESSION.
//
// TEST_DEPS: src/Integration/IntakeActions.mm ../../core/intake/fb2k/IntakeActionFlow.cpp
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdk -include @PROJECT@/Tests/FakeSdk/Dispatch.h
// TEST_FRAMEWORKS: AppKit
//

#include "ActionsHost.h"

#include <mach-o/dyld.h>
#include <spawn.h>
#include <sys/wait.h>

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
    // Only what has no record yet: one that exists is never written again.
    if (std::getenv("INTAKE_RECORD") != nullptr && contents(file).empty()) std::ofstream(file, std::ios::binary) << is;
    actions::compare(is, contents(file));
}

using namespace jl::intake;

// Sessions with what only this program has: the alerts without a window for them.
class HostScript : public actions::PlacementScript {
public:
    using PlacementScript::PlacementScript;
    struct ModalCase {
        const char *name;
        void (HostScript::*run)();
    };
    static const std::vector<ModalCase> &modalCases() {
        static const std::vector<ModalCase> all = {
            {"without a window", &HostScript::appModal},
            {"quit before an alert without a window", &HostScript::quitBeforeModal},
            {"execute and delete without a window", &HostScript::appModalPlacement},
            {"quit before Execute without a window", &HostScript::quitBeforeExecute},
            {"quit before Delete without a window", &HostScript::quitBeforeDelete},
        };
        return all;
    }
    void runModal(const std::string &name) {
        for (const ModalCase &c : modalCases()) {
            if (c.name != name) continue;
            (this->*c.run)();
            parts();
        }
    }

private:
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
    void noAlertAfterQuit() {
        host::g_window = nil;
        host::g_modal = ^NSModalResponse(NSAlert *) {
            world().say("NOT AFTER QUIT");
            return NSAlertFirstButtonReturn;
        };
        g_beforeRunLoop = [this] {
            w_.say("quit");
            s_.shutdown();
        };
    }
    void quitBeforeModal() {
        albumsToAssign();
        begin();
        noAlertAfterQuit();
        click({1}, "Assign to other");
        ends(0, collections_);
    }
    void appModalPlacement() {
        approved(1);
        placed(2);
        begin();
        host::g_window = nil;
        __block NSModalResponse response = NSAlertFirstButtonReturn;
        host::g_modal = ^NSModalResponse(NSAlert *alert) {
            world().say("app-modal:\n" + host::AlertSheet(alert).asked());
            return response;
        };
        click({1}, "Execute");
        ends(0, dryRun({1}));
        spawned();
        ends(0, rows({1}));
        loaded();
        click({2}, "Delete");
        ends(0, rows({2}));
        loaded();
        inPlaylist(2, 1);
        response = NSAlertThirdButtonReturn;
        click({2}, "Delete");
        swapEnds();
        ends(0, rows({2}));
        loaded();
        response = NSAlertSecondButtonReturn;
        click({2}, "Delete");
        // The window that was there at the click is gone, another one has come.
        step("the window at the click");
        host::g_window = host::newWindow();
        click({1}, "Execute");
        ends(0, dryRun({1}));
        w_.say(host::g_alerts.back().window == host::g_window ? "in foobar2000's window" : "elsewhere");
        pressButton(1);
        click({1}, "Execute");
        host::g_window = host::newWindow();
        ends(0, dryRun({1}));
        w_.say(host::g_alerts.back().window == host::g_window ? "in the window of now" : "in the one of the click");
        pressButton(1);
    }
    void quitBeforeExecute() {
        approved(1);
        begin();
        noAlertAfterQuit();
        click({1}, "Execute");
        ends(0, dryRun({1}));
    }
    void quitBeforeDelete() {
        placed(1);
        begin();
        noAlertAfterQuit();
        click({1}, "Delete");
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
        for (const auto &named : actions::PlacementScript::cases()) {
            g_context = named.name;
            isAsRecorded(ownProcess(named.name), folder() + "../../../core/intake/tests/fixtures/actions/" + actions::fileName(named.name));
        }
        for (const auto &named : HostScript::modalCases()) {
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
            script.runModal(session);
        } catch (const std::exception &e) {
            CHECK(false, e.what());
        }
        jl::intake::setLogBackend(nullptr);
        std::ofstream(std::getenv("ACTIONS_OUT"), std::ios::binary) << actions::record(world());
        CHECK(!world().seen.empty(), "something was seen");
    }
}
