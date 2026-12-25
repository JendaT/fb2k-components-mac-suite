//
//  IntakeRunProcessesTests.mm
//  foo_jl_intake_mac
//
//  A run's process on the Mac (IntakeRunProcesses): liveness by pid and
//  start time, watchExitOnMac, and an adopted run of the mock end to end (a
//  real orphan process, so waitpid gets ECHILD as in production).
//  IntakeExecuteTrackerTests has the search for a run's writer.
//
//  Hermetic: temp directories only (MockCliSupport.h), the mock with a
//  fresh state directory, every wait bounded, leftovers swept.
//
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeRunFiles.mm
// TEST_DEPS: src/Core/IntakeCliMac.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: Cocoa
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCliMac.h"
#include "../src/Core/IntakeRunFiles.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <atomic>
#include <memory>
#include <string>
#include <vector>

using namespace intake;

namespace {

dispatch_queue_t g_queue;

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

// A pid that existed a moment ago and has been reaped.
pid_t deadPid() {
    pid_t pid = 0;
    char arg0[] = "/usr/bin/true";
    char *argv[] = {arg0, nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, arg0, nullptr, nullptr, argv, envp) != 0) return 0;
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    return pid;
}

// /bin/sleep <seconds> as a child of this process.
pid_t spawnSleep(const char *seconds) {
    pid_t pid = 0;
    char arg0[] = "/bin/sleep";
    std::string s = seconds;
    char *argv[] = {arg0, &s[0], nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, arg0, nullptr, nullptr, argv, envp) != 0) return 0;
    return pid;
}

} // namespace

static void testLiveness() {
    g_context = "liveness";
    ProcessStartTime me;
    CHECK(readProcessStartTime(getpid(), me) && me.seconds > 0, "this process's start time");
    CHECK(processIsLive(getpid(), me), "live: the pid exists and the start time matches");
    pid_t dead = deadPid();
    CHECK(dead > 0 && !processIsLive(dead, me), "dead: the pid is gone");
    ProcessStartTime later = me;
    later.seconds += 1;
    CHECK(!processIsLive(getpid(), later), "reused pid: another start time (seconds)");
    ProcessStartTime otherMicros = me;
    otherMicros.micros = (me.micros + 1) % 1000000;
    CHECK(!processIsLive(getpid(), otherMicros), "reused pid: another start time (microseconds)");
    ProcessStartTime ignored;
    CHECK(!readProcessStartTime(0, ignored) && !readProcessStartTime(-1, ignored), "no start time for 0 or -1");
    CHECK(!processIsLive(1, me), "launchd (another user's, or another start time) is never one of our runs");
}

// --- watchExitOnMac ---

static void testExitWatch() {
    g_context = "exit-watch";
    // A child of ours: reported once, and reaped by the watch.
    pid_t child = spawnSleep("0.3");
    ProcessStartTime start;
    CHECK(child > 0 && readProcessStartTime(child, start), "a sleeping child");
    auto fired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    {
        auto watch = watchExitOnMac()(child, start, laneOn(g_queue), [fired, sem]() {
            (*fired)++;
            dispatch_semaphore_signal(sem);
        });
        CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0,
              "its exit is reported");
        dispatch_sync(g_queue, ^{});
    }
    CHECK_EQ(fired->load(), 1, "once");
    int status = 0;
    CHECK(waitpid(child, &status, WNOHANG) == -1 && errno == ECHILD, "reaped: no zombie left");

    // A pid that is already gone: reported at once.
    pid_t dead = deadPid();
    auto deadFired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t deadSem = dispatch_semaphore_create(0);
    auto t0 = mock::Clock::now();
    auto deadWatch = watchExitOnMac()(dead, start, laneOn(g_queue), [deadFired, deadSem]() {
        (*deadFired)++;
        dispatch_semaphore_signal(deadSem);
    });
    CHECK(dispatch_semaphore_wait(deadSem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0 &&
              mock::secondsSince(t0) < 3,
          "a dead pid is reported at once");

    // A live pid with another start time (a reused pid): reported at once,
    // and never waited for.
    pid_t other = spawnSleep("5");
    auto otherFired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t otherSem = dispatch_semaphore_create(0);
    ProcessStartTime wrong{1, 0};
    t0 = mock::Clock::now();
    {
        auto reused = watchExitOnMac()(other, wrong, laneOn(g_queue), [otherFired, otherSem]() {
            (*otherFired)++;
            dispatch_semaphore_signal(otherSem);
        });
        CHECK(dispatch_semaphore_wait(otherSem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) == 0 &&
                  mock::secondsSince(t0) < 3,
              "another start time: reported at once, not after the 5 s sleep");
        dispatch_sync(g_queue, ^{});
    }
    CHECK(::kill(other, 0) == 0, "and never signalled");
    ::kill(other, SIGKILL);
    while (waitpid(other, &status, 0) < 0 && errno == EINTR) {
    }

    // Cancelled before the exit: never reported.
    pid_t cancelled = spawnSleep("0.3");
    ProcessStartTime cancelledStart;
    readProcessStartTime(cancelled, cancelledStart);
    auto cancelledFired = std::make_shared<std::atomic<int>>(0);
    {
        auto watch = watchExitOnMac()(cancelled, cancelledStart, laneOn(g_queue), [cancelledFired]() { (*cancelledFired)++; });
        watch->cancel();
    }
    usleep(800 * 1000);
    dispatch_sync(g_queue, ^{});
    CHECK_EQ(cancelledFired->load(), 0, "a cancelled watch never reports");
    CHECK(waitpid(cancelled, &status, 0) == cancelled, "the cancelled watch did not reap it");
}

// --- an adopted run of the mock, end to end ---

static void testAdoptedMockRun() {
    g_context = "adopted-run";
    std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state set up");
    mock::writeFile(state + "/execute.start", "approved-placing\n");
    mock::writeFile(state + "/execute.next", "approved-placed\n");
    mock::setMode(state, "execute", "slow-real 1.5");
    std::string dir = mock::newDir("cache");
    const std::string stem = "execute-adopt-1";
    const std::string out = dir + "/" + runOutputName(stem);

    // The way an earlier foobar2000 left it: an orphan in its own process
    // group (set -m), stdout to the run's output file, not our child.
    std::string pidText;
    int rc = mock::runCapture({"/bin/sh", "-c",
                               "set -m; \"$0\" execute itk_00000010 --json > \"$1\" 2>/dev/null < /dev/null & echo $!",
                               mock::mockPath(), out},
                              mock::mockEnv(state), pidText);
    const pid_t pid = (pid_t)atoi(pidText.c_str());
    CHECK(rc == 0 && pid > 1, "the orphan mock started");
    ProcessStartTime start;
    CHECK(readProcessStartTime(pid, start), "its start time");
    struct proc_bsdinfo info;
    memset(&info, 0, sizeof info);
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, (int)sizeof info) == (int)sizeof info &&
        (pid_t)info.pbi_pgid == pid) {
        mock::trackGroup(pid, pid);
    }
    RunFile file;
    file.command = CliCommand::Execute;
    file.pid = pid;
    file.start = start;
    file.ids = {"itk_00000010"};
    file.rootPaths = {state + "/root/income/dump/Fixture Artist - Approved Album"};
    file.output = runOutputName(stem);
    std::string error;
    CHECK(writeRunFile(dir, stem, file, error), "its run file");

    LeftoverScan scan = scanLeftoverRuns(dir, processIsLive);
    CHECK(scan.adopt.size() == 1 && scan.adopt[0].stem == stem && scan.finish.empty() && scan.swept.empty(),
          "the live run is adopted, its files kept");
    const std::string sidecar = state + "/root/income/dump/Fixture Artist - Approved Album/.intake.json";
    CHECK(mock::waitUntil([&] { return mock::readFile(sidecar).find("\"status\": \"placing\"") != std::string::npos; },
                          5.0),
          "while it runs the sidecar says placing (execute.start)");

    auto fired = std::make_shared<std::atomic<int>>(0);
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    auto watch = watchExitOnMac()(pid, start, laneOn(g_queue), [fired, sem]() {
        (*fired)++;
        dispatch_semaphore_signal(sem);
    });
    CHECK(dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC)) == 0,
          "the adopted run's exit is reported (a PROC source on a pid that is not our child)");
    watch.reset();
    int status = 0;
    CHECK(waitpid(pid, &status, WNOHANG) == -1 && errno == ECHILD, "not our child: waitpid says ECHILD");
    CHECK(mock::readFile(sidecar).find("\"status\": \"placed\"") != std::string::npos, "the sidecar ends placed");

    std::string text;
    CHECK(readRunOutput(dir, runOutputName(stem), text, error), "its output is read");
    EnvelopeResult envelope = parseDetachedOutput(text, error);
    CHECK(envelope.outcome == CliOutcome::Ok && idsInData(envelope.data) == v({"itk_00000010"}),
          "parsed without an exit code: Ok");
    std::vector<MutationRoot> roots = {{"itk_00000010", file.rootPaths[0], IntakeStatus::Unknown}};
    RunSummary summary = summarizeRun(CliCommand::Execute, roots, envelope);
    CHECK(summary.outcome.consoleLine == "execute: done for 1 root" && summary.outcome.rootErrors.empty(),
          "execute: done for 1 root");

    // Found dead by a later scan (the run ended while foobar2000 was away).
    LeftoverScan later = scanLeftoverRuns(dir, processIsLive);
    CHECK(later.adopt.empty() && later.finish.size() == 1 && later.finish[0].output == text,
          "a later session finishes it from its output");
    CHECK_EQ(deleteRunFiles(dir, stem), 2, "then both files are deleted");
    CHECK(mock::listDir(dir).empty(), "nothing left in the folder");
    std::string log = mock::callsLog(state);
    CHECK(log.find("execute\titk_00000010\t--json\n") != std::string::npos, "calls.log: execute itk_00000010 --json");
}

int main() {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_queue = dispatch_queue_create("intake.tests.tracker", DISPATCH_QUEUE_SERIAL);
        testLiveness();
        testExitWatch();
        testAdoptedMockRun();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
