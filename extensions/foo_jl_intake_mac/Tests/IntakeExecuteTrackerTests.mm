//
//  IntakeExecuteTrackerTests.mm
//  foo_jl_intake_mac
//
//  findOutputWriter (IntakeRunProcesses): the process that still writes the
//  output of a run whose pid was never recorded, and the leftover scan with
//  it. By itself, because the system's search can hang in the kernel
//  (IntakeRunFilesTests has the rest).
//
//  Hermetic: temp directories only (MockCliSupport.h), every wait bounded,
//  leftovers swept.
//
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeRunFiles.mm src/Core/IntakeRunProcesses.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: Cocoa
//

#import <Foundation/Foundation.h>

#include "RunFilesOnDisk.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <string>

using namespace intake;

namespace {

// A child of ours whose stdout is `path`, in its own process group (as the
// runner spawns the CLI): /bin/sleep <seconds>.
pid_t spawnSleepWritingTo(const std::string &path, const char *seconds) {
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    posix_spawn_file_actions_init(&actions);
    posix_spawnattr_init(&attr);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, path.c_str(), O_WRONLY | O_APPEND, 0);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attr, 0);
    pid_t pid = 0;
    char arg0[] = "/bin/sleep";
    std::string s = seconds;
    char *argv[] = {arg0, &s[0], nullptr};
    char *envp[] = {nullptr};
    const int rc = posix_spawn(&pid, arg0, &actions, &attr, argv, envp);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return rc == 0 ? pid : 0;
}

} // namespace

static void testOutputWriter() {
    g_context = "output-writer";
    std::string real = mock::newDir("provisional-real");
    const std::string out = real + "/execute-real.json";
    mock::writeFile(out, "");
    RunFile provisional;
    provisional.provisional = true;
    provisional.ids = {"itk_00000010"};
    provisional.output = runOutputName("execute-real");
    mock::writeFile(real + "/" + runFileName("execute-real"), formatRunFile(provisional));
    std::int64_t found = 0;
    ProcessStartTime foundStart;
    int mine = ::open(out.c_str(), O_RDONLY);
    CHECK(mine >= 0 && !findOutputWriter(out, found, foundStart), "this process is never its own run's writer");
    // Killed below; the look at every process takes long on a busy Mac, and
    // the child must not end by itself before it.
    pid_t child = spawnSleepWritingTo(out, "600");
    ProcessStartTime childStart;
    CHECK(child > 0 && readProcessStartTime(child, childStart), "a child writing the output");
    if (child > 0) mock::trackGroup(child, child);
    CHECK(findOutputWriter(out, found, foundStart) && found == child && foundStart == childStart,
          "findOutputWriter: the child, with its start time");
    LeftoverScan held = scanLeftoverRuns(real, processIsLive);
    CHECK(held.adopt.size() == 1 && held.adopt[0].file.pid == child && held.adopt[0].file.start == childStart &&
              held.finish.empty() && held.swept.empty(),
          "the default lookup adopts it (a live run whose pid was never written)");
    if (child > 0) {
        ::kill(child, SIGKILL);
        int status = 0;
        while (waitpid(child, &status, 0) < 0 && errno == EINTR) {
        }
    }
    CHECK(!findOutputWriter(out, found, foundStart), "no writer once it has exited (a reader is not this process)");
    LeftoverScan ended = scanLeftoverRuns(real, processIsLive);
    CHECK(ended.adopt.empty() && ended.finish.size() == 1 &&
              parseDetachedOutput(ended.finish[0].output, ended.finish[0].outputError).outcome == CliOutcome::NoCli,
          "then it is finished: an empty output is E_NO_CLI");
    CHECK(!findOutputWriter(real + "/missing.json", found, foundStart), "no writer for a missing file");
    if (mine >= 0) ::close(mine);
}

int main() {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testOutputWriter();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
