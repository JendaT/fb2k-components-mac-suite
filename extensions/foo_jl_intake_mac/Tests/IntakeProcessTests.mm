//
//  IntakeProcessTests.mm
//  foo_jl_intake_mac
//
//  IntakeProcess against Tests/mock-cli/intake-mock (every mode that
//  matters to the runner) and a few tiny shell scripts for process
//  mechanics the mock has no mode for (exit 126/127, self-kill, ignored
//  SIGTERM, an orphan holding stdout). Budgets are ~300 ms; timing asserts
//  have generous upper bounds. Every wait is bounded, and leftover
//  processes are swept (MockCliSupport.h).
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeEnvelope.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeEnvelope.h"
#include "../src/Core/IntakeProcess.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <algorithm>
#include <atomic>
#include <memory>

using intake::BudgetPolicy;
using intake::CliOutcome;
using intake::OutputTarget;
using intake::ProcessEnd;
using intake::ProcessResult;
using intake::ProcessRunner;
using intake::ProcessSpec;

namespace {

using mock::Clock;

dispatch_queue_t g_callbacks;

// Shared with the handlers, so a completion arriving after a timed-out wait
// never writes into a dead stack frame.
struct Run {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    std::atomic<int> budgetCalls{0};
    double budgetAt = -1;   // seconds from start; written on g_callbacks
    bool completed = false; // written on g_callbacks before the signal
    ProcessResult result;
    Clock::time_point start;
};

// A long budget for the calls that must not time out (a loaded machine can
// take longer than 300 ms just to start bash); the timeout tests set short
// budgets themselves.
intake::ProcessLimits testLimits() {
    intake::ProcessLimits l;
    l.budgetSeconds = 10;
    l.termGraceSeconds = 0.5;
    l.killGraceSeconds = 0.5;
    l.hardCapSeconds = 60;
    l.drainGraceSeconds = 0.3;
    return l;
}

ProcessSpec mockSpec(const std::string &state, std::vector<std::string> args,
                     BudgetPolicy policy = BudgetPolicy::KillAtBudget,
                     OutputTarget output = OutputTarget::Pipes) {
    ProcessSpec spec;
    spec.executable = mock::mockPath();
    spec.arguments = {mock::mockPath()};
    spec.arguments.insert(spec.arguments.end(), args.begin(), args.end());
    spec.environment = mock::mockEnv(state);
    spec.policy = policy;
    spec.output = output;
    spec.limits = testLimits();
    return spec;
}

ProcessSpec scriptSpec(const std::string &script, BudgetPolicy policy = BudgetPolicy::KillAtBudget) {
    ProcessSpec spec;
    spec.executable = script;
    spec.arguments = {script};
    spec.environment = mock::mockEnv("");
    spec.policy = policy;
    spec.limits = testLimits();
    return spec;
}

std::shared_ptr<Run> startRun(ProcessRunner &runner, ProcessSpec spec) {
    auto run = std::make_shared<Run>();
    run->start = Clock::now();
    runner.start(
        std::move(spec), g_callbacks,
        [run](pid_t) {
            run->budgetCalls++;
            run->budgetAt = mock::secondsSince(run->start);
        },
        [run](ProcessResult &&r) {
            run->result = std::move(r);
            run->completed = true;
            if (run->result.pid > 0) mock::trackGroup(run->result.pid, run->result.pid);
            dispatch_semaphore_signal(run->done);
        });
    return run;
}

bool wait(const std::shared_ptr<Run> &run, double seconds = 20) {
    return dispatch_semaphore_wait(run->done, dispatch_time(DISPATCH_TIME_NOW,
                                                            (int64_t)(seconds * NSEC_PER_SEC))) == 0;
}

std::shared_ptr<Run> runToEnd(ProcessRunner &runner, ProcessSpec spec, double seconds = 20) {
    auto run = startRun(runner, std::move(spec));
    if (!wait(run, seconds)) printf("  (no completion within %.0f s)\n", seconds);
    return run;
}

std::string writeScript(const std::string &dir, const std::string &name, const std::string &body,
                        mode_t mode = 0755) {
    std::string path = dir + "/" + name;
    mock::writeFile(path, "#!/bin/bash\n" + body, mode);
    return path;
}

intake::EnvelopeResult parsed(const Run &run) {
    return intake::interpretProcessResult(run.result);
}

// --- tests ---

void testPipesBasic(ProcessRunner &runner) {
    g_context = "pipes";
    std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state set up");
    auto run = runToEnd(runner, mockSpec(state, {"status", "--json"}));
    CHECK(run->completed, "completion arrived");
    CHECK(run->result.end == ProcessEnd::Exited, "exited");
    CHECK_EQ(run->result.exitCode, 0, "exit code");
    CHECK(run->result.stdoutEOF, "stdout reached EOF");
    CHECK(run->result.stderrData.empty(), "no stderr");
    CHECK_EQ(run->budgetCalls.load(), 0, "no budget report");
    intake::EnvelopeResult env = parsed(*run);
    CHECK(env.outcome == CliOutcome::Ok, "status parses as Ok");
    CHECK_EQ(intake::idsInData(env.data).size(), 16, "16 roots");
}

void testFilesOutput(ProcessRunner &runner) {
    g_context = "files";
    std::string state = mock::setupState();
    std::string out = mock::newDir("out");
    // Files output without an output directory: refused before spawning.
    auto run = runToEnd(runner, mockSpec(state, {"status", "--json"}, BudgetPolicy::ReportAtBudget,
                                         OutputTarget::Files));
    CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnStage == "output directory",
          "files: no output directory, no spawn");
    CHECK(mock::callsLog(state).find("status") == std::string::npos, "files: the mock never ran");

    ProcessSpec spec = mockSpec(state, {"status", "--json"}, BudgetPolicy::ReportAtBudget,
                                OutputTarget::Files);
    spec.outputDirectory = out + "/nested/dir"; // created on demand
    run = runToEnd(runner, spec);
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 0, "files: exited 0");
    CHECK(run->result.outputError.empty(), "files: output read back");
    CHECK(parsed(*run).outcome == CliOutcome::Ok, "files: status parses as Ok");
    CHECK(mock::listDir(out + "/nested/dir").empty(), "files: output files deleted after reading");
    CHECK(run->result.stdoutPath.empty(), "files: no path reported without keepOutputFiles");

    spec.keepOutputFiles = true;
    run = runToEnd(runner, spec);
    CHECK(!run->result.stdoutPath.empty() && mock::fileExists(run->result.stdoutPath),
          "keep: stdout file kept");
    CHECK(mock::fileExists(run->result.stderrPath), "keep: stderr file kept");
    CHECK(mock::readFile(run->result.stdoutPath) == run->result.stdoutData,
          "keep: file content equals the result");
    struct stat st;
    CHECK(stat(run->result.stdoutPath.c_str(), &st) == 0 && (st.st_mode & 0777) == 0600,
          "keep: output file is private (0600)");
    unlink(run->result.stdoutPath.c_str());
    unlink(run->result.stderrPath.c_str());
}

void testSpawnFailures(ProcessRunner &runner, const std::string &scripts) {
    g_context = "spawn-failures";
    auto run = runToEnd(runner, scriptSpec("/nonexistent/intake-cli"));
    CHECK(run->result.end == ProcessEnd::SpawnFailed, "missing binary: spawn failed");
    CHECK_EQ(run->result.spawnErrno, ENOENT, "missing binary: ENOENT");
    CHECK(run->result.spawnErrorText == strerror(ENOENT), "missing binary: the system's words");
    CHECK(run->result.pid == 0, "missing binary: no pid");
    intake::EnvelopeResult env = parsed(*run);
    CHECK(env.outcome == CliOutcome::NoCli && env.errors.size() == 1 &&
              env.errors[0].code == intake::kErrorNoCli,
          "missing binary: E_NO_CLI");

    std::string noExec = writeScript(scripts, "not-executable", "echo hi\n", 0644);
    run = runToEnd(runner, scriptSpec(noExec));
    CHECK(run->result.end == ProcessEnd::SpawnFailed, "chmod -x: spawn failed");
    CHECK_EQ(run->result.spawnErrno, EACCES, "chmod -x: EACCES");
    CHECK(parsed(*run).outcome == CliOutcome::NoCli, "chmod -x: E_NO_CLI");

    ProcessSpec nul = scriptSpec("/bin/echo");
    nul.arguments.push_back(std::string("a\0b", 3));
    run = runToEnd(runner, nul);
    CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnErrno == EINVAL &&
              run->result.spawnStage == "arguments",
          "an argument with a NUL byte is refused");

    ProcessSpec relative = scriptSpec("/bin/echo");
    relative.output = OutputTarget::Files;
    relative.outputDirectory = "relative/out";
    run = runToEnd(runner, relative);
    CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnStage == "output directory",
          "a relative output directory is refused");

    ProcessSpec underFile = scriptSpec("/bin/echo");
    underFile.output = OutputTarget::Files;
    underFile.outputDirectory = noExec + "/out"; // a path below a regular file
    run = runToEnd(runner, underFile);
    CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnStage == "output directory",
          "an uncreatable output directory fails the spawn");
}

void testExitStatuses(ProcessRunner &runner, const std::string &scripts) {
    g_context = "exit-statuses";
    auto run = runToEnd(runner, scriptSpec(writeScript(scripts, "exit127", "exit 127\n")));
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 127, "exit 127 seen");
    CHECK(parsed(*run).outcome == CliOutcome::NoCli, "exit 127: E_NO_CLI");

    run = runToEnd(runner, scriptSpec(writeScript(scripts, "exit126", "exit 126\n")));
    CHECK(run->result.exitCode == 126 && parsed(*run).outcome == CliOutcome::NoCli, "exit 126: E_NO_CLI");

    run = runToEnd(runner, scriptSpec(writeScript(scripts, "selfkill", "kill -KILL $$\n")));
    CHECK(run->result.end == ProcessEnd::Signaled && run->result.termSignal == SIGKILL,
          "a self-inflicted SIGKILL is reported");
    CHECK(!run->result.killedForTimeout, "not counted as our timeout kill");
    CHECK(parsed(*run).outcome == CliOutcome::NoCli, "death by a foreign signal: E_NO_CLI");

    // The mock refuses to run without INTAKE_MOCK_STATE: exit 64.
    run = runToEnd(runner, mockSpec("", {"status", "--json"}));
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 64, "mock refusal: exit 64");
    CHECK(!run->result.stderrData.empty(), "mock refusal: the reason is on stderr");
    CHECK(parsed(*run).outcome == CliOutcome::NoCli, "mock refusal: E_NO_CLI");
}

void testHangKilledAtBudget(ProcessRunner &runner) {
    g_context = "hang";
    std::string state = mock::setupState();
    mock::setMode(state, "status", "hang");
    ProcessSpec spec = mockSpec(state, {"status", "--json"});
    spec.limits.budgetSeconds = 0.5; // the mock writes hang.pid well before this
    spec.limits.termGraceSeconds = 1.0;
    spec.limits.killGraceSeconds = 1.0;
    auto run = startRun(runner, spec);
    bool hanging = mock::waitUntil([&] { return mock::fileExists(state + "/hang.pid"); }, 5.0);
    CHECK(hanging && !run->completed, "the mock is hanging with its sleeping child");
    mock::trackHangPids(state);
    CHECK(wait(run), "completion arrived");
    const ProcessResult &r = run->result;

    CHECK_EQ(run->budgetCalls.load(), 1, "the budget is reported once");
    CHECK(r.budgetExceeded && r.killedForTimeout, "killed for its budget");
    CHECK(r.end == ProcessEnd::Signaled, "ended by a signal");
    // SIGTERM worked: the child's signal mask was clean even though it was
    // spawned from a GCD thread, so no SIGKILL was needed.
    CHECK_EQ(r.termSignal, SIGTERM, "SIGTERM ended it");
    CHECK(r.elapsedSeconds >= 0.45, "not before the budget");
    CHECK(r.elapsedSeconds < 0.5 + 1.0 + 0.3 + 1.5, "within budget + grace (+ slack)");
    intake::EnvelopeResult env = parsed(*run);
    CHECK(env.outcome == CliOutcome::Timeout && env.errors.size() == 1 &&
              env.errors[0].code == intake::kErrorCliTimeout,
          "E_CLI_TIMEOUT");

    CHECK(r.pid > 0 && mock::notOurChild(r.pid), "no zombie: the leader was reaped");
    CHECK(mock::waitUntil([&] { return mock::groupGone(r.pid); }, 3.0), "the process group is gone");
    int shell = 0, child = 0;
    sscanf(mock::readFile(state + "/hang.pid").c_str(), "%d %d", &shell, &child);
    CHECK(shell == r.pid, "hang.pid names the leader");
    CHECK(child > 0 && mock::waitUntil([&] { return mock::pidGone(child); }, 3.0),
          "the sleeping grandchild holding stdout is dead");
    mock::killLeftovers();
}

void testSigtermIgnoredEscalates(ProcessRunner &runner, const std::string &scripts) {
    g_context = "sigkill-escalation";
    // Ignored signals survive fork and exec, so the sleep ignores TERM too.
    std::string script = writeScript(scripts, "ignore-term", "trap '' TERM\nsleep 30 &\nwait\n");
    ProcessSpec spec = scriptSpec(script);
    spec.limits.budgetSeconds = 1.0; // bash must have run the trap before SIGTERM
    spec.limits.termGraceSeconds = 0.7;
    spec.limits.killGraceSeconds = 0.3;
    auto run = runToEnd(runner, spec);
    const ProcessResult &r = run->result;
    CHECK(r.end == ProcessEnd::Signaled && r.termSignal == SIGKILL, "SIGKILL after the grace");
    CHECK(r.killedForTimeout, "killed for its budget");
    CHECK(r.elapsedSeconds >= 1.0 + 0.7 - 0.05, "SIGKILL waited for the SIGTERM grace, not the abandon grace");
    CHECK(r.elapsedSeconds < 1.0 + 0.7 + 0.3 + 1.5, "and not much longer");
    CHECK(mock::waitUntil([&] { return mock::groupGone(r.pid); }, 3.0), "the group is gone");
    CHECK(mock::notOurChild(r.pid), "no zombie");
    mock::killLeftovers();
}

void testOrphanHoldingStdout(ProcessRunner &runner, const std::string &scripts) {
    g_context = "orphan";
    std::string script = writeScript(scripts, "orphan",
                                     "sleep 30 &\n"
                                     "echo '{\"ok\":true,\"data\":[],\"errors\":[]}'\n"
                                     "exit 0\n");
    ProcessSpec spec = scriptSpec(script);
    auto run = runToEnd(runner, spec);
    const ProcessResult &r = run->result;
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0, "the leader exited 0");
    CHECK(!r.stdoutEOF, "stdout never reached EOF (the orphan holds it)");
    CHECK(r.elapsedSeconds < 0.3 + 1.5, "completion at most the drain grace after exit");
    CHECK(!r.killedForTimeout && run->budgetCalls.load() == 0, "no timeout");
    CHECK(parsed(*run).outcome == CliOutcome::Ok, "what was written before exit still parses");
    CHECK(mock::waitUntil([&] { return mock::groupGone(r.pid); }, 3.0),
          "read-only call: the orphan is killed with its group");
    mock::killLeftovers();
}

void testBig(ProcessRunner &runner) {
    g_context = "big";
    std::string state = mock::setupState();
    mock::setMode(state, "status", "big");
    auto run = runToEnd(runner, mockSpec(state, {"status", "--json"}));
    const ProcessResult &r = run->result;
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0, "exited 0 (no pipe deadlock)");
    CHECK(r.stdoutData.size() >= (size_t)1 << 20, "about 1 MB read");
    CHECK(!r.stdoutTruncated, "under the 32 MB cap");
    intake::EnvelopeResult env = parsed(*run);
    CHECK(env.outcome == CliOutcome::Ok && intake::idsInData(env.data).size() > 1000,
          "the big status parses");
    CHECK(r.elapsedSeconds < 15, "finished in reasonable time");

    ProcessSpec capped = mockSpec(state, {"status", "--json"});
    capped.limits.stdoutCap = 100000;
    run = runToEnd(runner, capped);
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 0,
          "capped: the child still ran to the end (excess drained)");
    CHECK(run->result.stdoutTruncated, "capped: truncation flagged");
    CHECK_EQ(run->result.stdoutData.size(), 100000, "capped: exactly the cap kept");
    CHECK(parsed(*run).outcome == CliOutcome::NoCli, "capped: a truncated envelope is E_NO_CLI");
}

void testNoise(ProcessRunner &runner) {
    g_context = "noise";
    std::string state = mock::setupState();
    mock::setMode(state, "status", "noise");
    auto run = runToEnd(runner, mockSpec(state, {"status", "--json"}));
    const ProcessResult &r = run->result;
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0, "exited 0");
    CHECK(r.stderrTruncated, "140 KB of stderr is over the 64 KB cap");
    CHECK_EQ(r.stderrData.size(), 64 * 1024, "stderr kept up to the cap");
    CHECK(parsed(*run).outcome == CliOutcome::Ok, "envelope wrapped in whitespace still parses");

    ProcessSpec files = mockSpec(state, {"status", "--json"}, BudgetPolicy::ReportAtBudget,
                                 OutputTarget::Files);
    files.outputDirectory = mock::newDir("out");
    run = runToEnd(runner, files);
    CHECK(run->result.stderrTruncated && run->result.stderrData.size() == 64 * 1024,
          "files: stderr capped on read-back");
    CHECK(parsed(*run).outcome == CliOutcome::Ok, "files: still parses");
}

void testSlowMutatingCompletes(ProcessRunner &runner) {
    g_context = "slow-mutating";
    std::string state = mock::setupState();
    mock::setMode(state, "propose", "slow 1");
    mock::writeFile(state + "/propose.next", "b-proposed\n");
    ProcessSpec spec = mockSpec(state, {"propose", "itk_0000000b", "--json"},
                                BudgetPolicy::ReportAtBudget, OutputTarget::Files);
    spec.outputDirectory = mock::newDir("out");
    spec.limits.budgetSeconds = 0.3;
    auto run = runToEnd(runner, spec);
    const ProcessResult &r = run->result;
    CHECK_EQ(run->budgetCalls.load(), 1, "the timeout is reported");
    CHECK(run->budgetAt >= 0.25 && run->budgetAt + 0.3 < r.elapsedSeconds,
          "reported at the budget, well before the exit");
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0, "the command still completed");
    CHECK(r.budgetExceeded && !r.killedForTimeout, "ran past the budget, never signalled");
    CHECK(r.elapsedSeconds >= 0.95, "it ran its full second");
    intake::EnvelopeResult env = parsed(*run);
    CHECK(env.outcome == CliOutcome::Ok, "the real result is delivered");
    std::vector<std::string> ids = intake::idsInData(env.data);
    CHECK(ids.size() == 1 && ids[0] == "itk_0000000b", "the proposed root is in data");
    CHECK(!mock::fileExists(state + "/propose.next"), "its state change was applied");
}

void testHardCapKillsTheGroup(ProcessRunner &runner, const std::string &scripts) {
    g_context = "hard-cap-group";
    // The leader dies of SIGTERM; its background child ignores SIGTERM (an
    // ignored signal survives exec) and must not outlive the call.
    std::string script = writeScript(scripts, "hard-cap-group",
                                     "(trap '' TERM; exec sleep 30) &\n"
                                     "wait\n");
    ProcessSpec spec = scriptSpec(script, BudgetPolicy::ReportAtBudget);
    spec.output = OutputTarget::Files;
    spec.outputDirectory = mock::newDir("out");
    spec.limits.budgetSeconds = 0.2;
    spec.limits.hardCapSeconds = 1.0; // the subshell has set its trap by then
    auto run = runToEnd(runner, spec);
    const ProcessResult &r = run->result;
    CHECK(r.hardCapHit && r.killedForTimeout, "terminated at the hard cap");
    CHECK(r.end == ProcessEnd::Signaled && r.termSignal == SIGTERM, "the leader died of SIGTERM");
    CHECK(mock::waitUntil([&] { return mock::groupGone(r.pid); }, 3.0),
          "the member that ignores SIGTERM was SIGKILLed with the group");
    mock::killLeftovers();
}

void testHardCap(ProcessRunner &runner) {
    g_context = "hard-cap";
    std::string state = mock::setupState();
    mock::setMode(state, "propose", "hang");
    ProcessSpec spec = mockSpec(state, {"propose", "itk_0000000b", "--json"},
                                BudgetPolicy::ReportAtBudget, OutputTarget::Files);
    spec.outputDirectory = mock::newDir("out");
    spec.limits.budgetSeconds = 0.2;
    spec.limits.hardCapSeconds = 0.6;
    auto run = runToEnd(runner, spec);
    mock::trackHangPids(state);
    const ProcessResult &r = run->result;
    CHECK_EQ(run->budgetCalls.load(), 1, "the budget is reported first");
    CHECK(r.hardCapHit && r.killedForTimeout, "terminated at the hard cap");
    CHECK(r.end == ProcessEnd::Signaled && r.termSignal == SIGTERM, "by SIGTERM");
    CHECK(r.elapsedSeconds >= 0.55 && r.elapsedSeconds < 3.0, "at the hard cap, not the budget");
    CHECK(parsed(*run).outcome == CliOutcome::Timeout, "E_CLI_TIMEOUT");
    CHECK(mock::waitUntil([&] { return mock::groupGone(r.pid); }, 3.0), "the group is gone");
    mock::killLeftovers();
}

void testUnbounded(ProcessRunner &runner) {
    g_context = "unbounded";
    std::string state = mock::setupState();
    mock::setMode(state, "execute", "slow 0.6");
    ProcessSpec spec = mockSpec(state, {"execute", "itk_00000010", "--json"}, BudgetPolicy::Unbounded,
                                OutputTarget::Files);
    spec.outputDirectory = mock::newDir("out");
    // Every limit far below the run time: none of them applies to execute.
    spec.limits.budgetSeconds = 0.2;
    spec.limits.hardCapSeconds = 0.2;
    spec.limits.killGraceSeconds = 0.1;
    auto run = runToEnd(runner, spec);
    CHECK_EQ(run->budgetCalls.load(), 0, "no budget at all");
    CHECK(!run->result.budgetExceeded && !run->result.killedForTimeout && !run->result.hardCapHit,
          "never signalled, no budget and no hard cap");
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 0, "ran to the end");
    intake::EnvelopeResult env = parsed(*run);
    std::vector<std::string> ids = intake::idsInData(env.data);
    CHECK(env.outcome == CliOutcome::Ok && ids.size() == 1 && ids[0] == "itk_00000010",
          "execute result delivered");
}

// ReportOnly (execute and resume dry runs, doc 03 v1.2): the budget is
// reported and the process keeps running with no hard cap; cancelReadLane()
// leaves it alone too.
void testReportOnly(ProcessRunner &runner) {
    g_context = "report-only";
    std::string state = mock::setupState();
    mock::setMode(state, "execute", "slow 0.8");
    ProcessSpec spec = mockSpec(state, {"execute", "itk_00000010", "--dry-run", "--json"},
                                BudgetPolicy::ReportOnly, OutputTarget::Files);
    spec.outputDirectory = mock::newDir("out");
    // Budget and hard cap far below the run time: only the budget applies.
    spec.limits.budgetSeconds = 0.2;
    spec.limits.hardCapSeconds = 0.2;
    spec.limits.killGraceSeconds = 0.1;
    auto run = startRun(runner, spec);
    bool started = mock::waitUntil(
        [&] { return mock::callsLog(state).find("execute\titk_00000010\t--dry-run") != std::string::npos; }, 5.0);
    CHECK(started, "the dry run is running");
    CHECK_EQ(runner.cancelReadLane(), 0, "cancelReadLane signals nothing");
    CHECK(wait(run, 10), "the dry run completes");
    const ProcessResult &r = run->result;
    CHECK_EQ(run->budgetCalls.load(), 1, "the budget is reported");
    CHECK(r.budgetExceeded && !r.killedForTimeout && !r.hardCapHit && !r.cancelled,
          "ran past the budget, never signalled, no hard cap");
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0 && r.elapsedSeconds >= 0.75, "ran to the end");
    intake::EnvelopeResult env = parsed(*run);
    std::vector<std::string> ids = intake::idsInData(env.data);
    CHECK(env.outcome == CliOutcome::Ok && ids.size() == 1 && ids[0] == "itk_00000010",
          "the dry-run result is delivered");
    mock::killLeftovers();
}

void testCancelReadLane(ProcessRunner &runner) {
    g_context = "cancel";
    std::string state = mock::setupState();
    mock::setMode(state, "status", "hang");
    mock::setMode(state, "execute", "slow 0.8");
    mock::setMode(state, "propose", "slow 0.8");
    mock::writeFile(state + "/propose.next", "b-proposed\n");

    ProcessSpec read = mockSpec(state, {"status", "--json"});
    read.limits.budgetSeconds = 30;
    ProcessSpec exec = mockSpec(state, {"execute", "itk_00000010", "--json"}, BudgetPolicy::Unbounded,
                                OutputTarget::Files);
    exec.outputDirectory = mock::newDir("out");
    ProcessSpec mutate = mockSpec(state, {"propose", "itk_0000000b", "--json"}, BudgetPolicy::ReportAtBudget,
                                  OutputTarget::Files);
    mutate.outputDirectory = exec.outputDirectory;
    auto readRun = startRun(runner, read);
    auto execRun = startRun(runner, exec);
    auto mutateRun = startRun(runner, mutate);

    bool started = mock::waitUntil(
        [&] {
            std::string log = mock::callsLog(state);
            return mock::fileExists(state + "/hang.pid") &&
                   log.find("execute\titk_00000010") != std::string::npos &&
                   log.find("propose\titk_0000000b") != std::string::npos;
        },
        5.0);
    CHECK(started, "all three processes are running");
    mock::trackHangPids(state);
    CHECK_EQ(runner.runningCount(), 3, "three processes tracked");
    CHECK_EQ(runner.cancelReadLane(), 1, "only the read-lane process is signalled");

    CHECK(wait(readRun, 5), "the read call completes promptly");
    CHECK(readRun->result.cancelled, "marked cancelled");
    // 004.14: SIGTERM first; the mock's shell and its sleeping child die of it.
    CHECK(readRun->result.end == ProcessEnd::Signaled && readRun->result.termSignal == SIGTERM,
          "ended by SIGTERM, not SIGKILL");
    CHECK(readRun->result.elapsedSeconds < 3, "well before its 30 s budget");
    intake::EnvelopeResult readEnv = parsed(*readRun);
    CHECK(readEnv.outcome == CliOutcome::Cancelled && readEnv.errors.empty(),
          "cancelled is its own outcome, without an error");
    CHECK(mock::waitUntil([&] { return mock::groupGone(readRun->result.pid); }, 3.0),
          "the read group is gone");

    CHECK(wait(execRun, 10), "execute completes");
    CHECK(!execRun->result.cancelled && execRun->result.end == ProcessEnd::Exited &&
              execRun->result.exitCode == 0,
          "execute was left running and finished normally");
    CHECK(parsed(*execRun).outcome == CliOutcome::Ok, "execute result delivered");

    // A mutating call is never killed at quit: it may be halfway through
    // non-atomic sidecar writes (PLAN.md 3.2 on_quit, risk 2).
    CHECK(wait(mutateRun, 10), "propose completes");
    CHECK(!mutateRun->result.cancelled && !mutateRun->result.killedForTimeout &&
              mutateRun->result.end == ProcessEnd::Exited && mutateRun->result.exitCode == 0,
          "the mutating call was left running and finished normally");
    std::vector<std::string> proposed = intake::idsInData(parsed(*mutateRun).data);
    CHECK(proposed.size() == 1 && proposed[0] == "itk_0000000b", "propose result delivered");
    CHECK(!mock::fileExists(state + "/propose.next"), "its state change was applied");
    CHECK_EQ(runner.runningCount(), 0, "nothing left running");
    mock::killLeftovers();
}

// closeReadLane() (on_quit): a read-only call started after it is never
// spawned and completes as cancelled; the mutation lane still starts. Its own
// runner, so the shared one keeps an open read lane.
void testClosedReadLane() {
    g_context = "closed-lane";
    ProcessRunner closed;
    std::string state = mock::setupState();
    CHECK_EQ(closed.closeReadLane(), 0, "nothing running: nothing signalled");
    auto read = runToEnd(closed, mockSpec(state, {"version", "--json"}), 5);
    CHECK(read->completed, "the refused read call still completes");
    CHECK(read->result.cancelled && read->result.end == ProcessEnd::SpawnFailed && read->result.pid == 0 &&
              read->result.spawnStage == "read lane closed" && read->result.spawnErrno == ECANCELED,
          "cancelled, never spawned");
    intake::EnvelopeResult env = parsed(*read);
    CHECK(env.outcome == CliOutcome::Cancelled && env.errors.empty(), "interpreted as cancelled, no error");
    CHECK(mock::callsLog(state).find("version\t--json") == std::string::npos, "the CLI never ran");

    ProcessSpec mutate = mockSpec(state, {"version", "--json"}, BudgetPolicy::ReportAtBudget, OutputTarget::Files);
    mutate.outputDirectory = mock::newDir("out");
    auto run = runToEnd(closed, mutate);
    CHECK(!run->result.cancelled && run->result.end == ProcessEnd::Exited && parsed(*run).outcome == CliOutcome::Ok,
          "a mutation-lane call still runs");
    CHECK_EQ(closed.runningCount(), 0, "nothing left running");
    mock::killLeftovers();
}

struct SentSignal {
    pid_t pgid;
    int signal;
    Clock::time_point at;
};

std::mutex g_signalsMutex;
std::vector<SentSignal> g_signals;

int recordOnlySender(pid_t pgid, int signal) {
    std::lock_guard<std::mutex> lock(g_signalsMutex);
    g_signals.push_back({pgid, signal, Clock::now()});
    return 0; // pretend it was sent; the process never sees it
}

// The signals the stub recorded for `pgid`, in order.
std::vector<SentSignal> signalsFor(pid_t pgid) {
    std::lock_guard<std::mutex> lock(g_signalsMutex);
    std::vector<SentSignal> out;
    for (const SentSignal &s : g_signals) {
        if (s.pgid == pgid) out.push_back(s);
    }
    return out;
}

// The pid in a hanging mock's hang.pid (the group leader), or 0.
pid_t hangLeader(const std::string &state) {
    int shell = 0, child = 0;
    if (sscanf(mock::readFile(state + "/hang.pid").c_str(), "%d %d", &shell, &child) != 2) return 0;
    return shell;
}

void testAbandonUnkillable() {
    g_context = "abandon";
    ProcessRunner deaf(recordOnlySender);
    std::string state = mock::setupState();
    mock::setMode(state, "status", "hang");
    ProcessSpec spec = mockSpec(state, {"status", "--json"});
    // Short enough to exit on its own soon after the abandon.
    std::replace(spec.environment.begin(), spec.environment.end(),
                 std::string("INTAKE_MOCK_HANG_SECONDS=30"), std::string("INTAKE_MOCK_HANG_SECONDS=1.5"));
    spec.limits.budgetSeconds = 0.15;
    spec.limits.termGraceSeconds = 0.3;
    spec.limits.killGraceSeconds = 0.15;
    auto run = runToEnd(deaf, spec);
    mock::trackHangPids(state);
    const ProcessResult &r = run->result;
    CHECK(r.end == ProcessEnd::Abandoned, "reported as abandoned");
    CHECK(r.killedForTimeout, "after the timeout kill");
    CHECK(r.elapsedSeconds >= 0.55 && r.elapsedSeconds < 1.45, "at budget + SIGTERM grace + abandon grace");
    CHECK(parsed(*run).outcome == CliOutcome::Timeout, "E_CLI_TIMEOUT");
    {
        std::vector<SentSignal> sent = signalsFor(r.pid);
        CHECK(sent.size() == 2 && sent[0].signal == SIGTERM && sent[1].signal == SIGKILL,
              "SIGTERM, then SIGKILL, were sent to the group");
        if (sent.size() == 2) {
            const double gap = std::chrono::duration<double>(sent[1].at - sent[0].at).count();
            CHECK(gap >= 0.3 - 0.02 && gap < 0.3 + 0.5, "the SIGKILL came the SIGTERM grace after the SIGTERM");
        }
    }
    CHECK_EQ(deaf.runningCount(), 1, "still watched after the completion");
    CHECK(mock::waitUntil([&] { return deaf.runningCount() == 0; }, 10.0),
          "reaped once it exits on its own");
    CHECK(mock::notOurChild(r.pid), "no zombie after the late exit");
    mock::killLeftovers();
}

// The defaults are doc 03 v1.3's: SIGKILL no sooner than 10 s after the
// SIGTERM, then 2 s more before a process is abandoned.
void testKillDefaults() {
    g_context = "kill-defaults";
    intake::ProcessLimits limits;
    CHECK_FLOAT_EQ(limits.termGraceSeconds, 10.0, "SIGTERM -> SIGKILL: 10 s");
    CHECK_FLOAT_EQ(limits.killGraceSeconds, 2.0, "SIGKILL -> Abandoned: 2 s");
}

// Stop, Close and quit (cancelReadLane, closeReadLane; 004.14): SIGTERM at
// once, SIGKILL only after the SIGTERM grace, Abandoned the abandon grace
// after that. The stub swallows every signal, so the process lives on until
// its own sleep ends.
void testCancelSigtermFirst(bool close) {
    g_context = close ? "close-sigterm-first" : "cancel-sigterm-first";
    ProcessRunner deaf(recordOnlySender);
    std::string state = mock::setupState();
    mock::setMode(state, "status", "hang");
    ProcessSpec spec = mockSpec(state, {"status", "--json"});
    std::replace(spec.environment.begin(), spec.environment.end(),
                 std::string("INTAKE_MOCK_HANG_SECONDS=30"), std::string("INTAKE_MOCK_HANG_SECONDS=2"));
    spec.limits.budgetSeconds = 30;
    spec.limits.termGraceSeconds = 0.5;
    spec.limits.killGraceSeconds = 0.2;
    auto run = startRun(deaf, spec);
    CHECK(mock::waitUntil([&] { return mock::fileExists(state + "/hang.pid"); }, 5.0), "the mock is hanging");
    mock::trackHangPids(state);
    const pid_t leader = hangLeader(state);
    const Clock::time_point cancelledAt = Clock::now();
    CHECK_EQ(close ? deaf.closeReadLane() : deaf.cancelReadLane(), 1, "the read call is marked");

    std::this_thread::sleep_for(std::chrono::milliseconds(250));
    std::vector<SentSignal> early = signalsFor(leader);
    CHECK(early.size() == 1 && early[0].signal == SIGTERM, "SIGTERM at once, no SIGKILL yet");
    CHECK(!run->completed, "not completed before the SIGKILL is due");

    CHECK(wait(run, 5), "the completion arrives");
    std::vector<SentSignal> sent = signalsFor(leader);
    CHECK(sent.size() == 2 && sent[0].signal == SIGTERM && sent[1].signal == SIGKILL, "then SIGKILL");
    if (sent.size() == 2) {
        const double killAfter = std::chrono::duration<double>(sent[1].at - cancelledAt).count();
        CHECK(killAfter >= 0.5 - 0.02 && killAfter < 0.5 + 0.5, "SIGKILL the SIGTERM grace after the cancel");
    }
    const ProcessResult &r = run->result;
    CHECK(r.cancelled && !r.killedForTimeout, "cancelled, not a timeout");
    CHECK(r.end == ProcessEnd::Abandoned, "abandoned: it ignored both signals");
    const double total = mock::secondsSince(cancelledAt);
    CHECK(total >= 0.5 + 0.2 - 0.05 && total < 0.5 + 0.2 + 1.0, "abandoned the abandon grace after the SIGKILL");
    CHECK(parsed(*run).outcome == CliOutcome::Cancelled, "cancelled is its own outcome");
    CHECK(mock::waitUntil([&] { return deaf.runningCount() == 0; }, 10.0), "reaped once it exits on its own");
    mock::killLeftovers();
}

// A cancel while the budget kill is already under way sends no second
// SIGTERM, and the SIGKILL keeps its due time.
void testCancelDuringBudgetKill() {
    g_context = "cancel-during-budget-kill";
    ProcessRunner deaf(recordOnlySender);
    std::string state = mock::setupState();
    mock::setMode(state, "status", "hang");
    ProcessSpec spec = mockSpec(state, {"status", "--json"});
    std::replace(spec.environment.begin(), spec.environment.end(),
                 std::string("INTAKE_MOCK_HANG_SECONDS=30"), std::string("INTAKE_MOCK_HANG_SECONDS=2"));
    spec.limits.budgetSeconds = 0.3;
    spec.limits.termGraceSeconds = 0.6;
    spec.limits.killGraceSeconds = 0.2;
    auto run = startRun(deaf, spec);
    CHECK(mock::waitUntil([&] { return run->budgetCalls.load() == 1; }, 5.0), "the budget elapsed");
    mock::trackHangPids(state);
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
    CHECK_EQ(deaf.cancelReadLane(), 1, "the call is still counted");
    CHECK(wait(run, 5), "the completion arrives");
    const ProcessResult &r = run->result;
    std::vector<SentSignal> sent = signalsFor(r.pid);
    CHECK(sent.size() == 2 && sent[0].signal == SIGTERM && sent[1].signal == SIGKILL,
          "one SIGTERM, one SIGKILL: the cancel sent nothing more");
    if (sent.size() == 2) {
        const double gap = std::chrono::duration<double>(sent[1].at - sent[0].at).count();
        CHECK(gap >= 0.6 - 0.02 && gap < 0.6 + 0.5, "the SIGKILL kept its due time");
    }
    CHECK(r.cancelled && r.killedForTimeout && r.end == ProcessEnd::Abandoned, "cancelled after the timeout kill");
    CHECK(mock::waitUntil([&] { return deaf.runningCount() == 0; }, 10.0), "reaped once it exits on its own");
    mock::killLeftovers();
}

std::atomic<bool> g_blockNextTerm{false};

// Sends like kill(-pgid), but the first SIGTERM after g_blockNextTerm is set
// holds the runner's queue for 1.5 s first, so the timer and exit events of
// other processes pile up behind it in the order they happen.
int blockingSender(pid_t pgid, int signal) {
    if (signal == SIGTERM && g_blockNextTerm.exchange(false)) usleep(1500 * 1000);
    return ::kill(-pgid, signal);
}

void testTimerRacingExit(const std::string &scripts) {
    g_context = "timer-vs-exit";
    ProcessRunner runner(blockingSender);
    g_blockNextTerm = true;
    // Its budget elapses at 0.1 s; the SIGTERM then blocks the queue to ~1.6 s.
    ProcessSpec blocker = scriptSpec(writeScript(scripts, "blocker", "exec sleep 5\n"));
    blocker.limits.budgetSeconds = 0.1;
    // These exit at ~0.5 s: after their budget or hard cap elapsed, but before
    // the blocked queue can run that timer. The timer then finds a zombie.
    std::string late = writeScript(scripts, "late-exit",
                                   "sleep 0.5\necho '{\"ok\":true,\"data\":[],\"errors\":[]}'\n");
    ProcessSpec readOnly = scriptSpec(late);
    readOnly.limits.budgetSeconds = 0.3;
    ProcessSpec mutating = scriptSpec(late, BudgetPolicy::ReportAtBudget);
    mutating.output = OutputTarget::Files;
    mutating.outputDirectory = mock::newDir("out");
    mutating.limits.budgetSeconds = 0.25;
    mutating.limits.hardCapSeconds = 0.3;
    auto a = startRun(runner, blocker);
    auto b = startRun(runner, readOnly);
    auto c = startRun(runner, mutating);
    bool done = wait(a);
    done = wait(b) && done;
    done = wait(c) && done;
    CHECK(done, "all three complete");
    CHECK(a->result.killedForTimeout, "the blocker was killed for its budget");
    CHECK(b->result.end == ProcessEnd::Exited && b->result.exitCode == 0 && !b->result.killedForTimeout &&
              !b->result.budgetExceeded && b->budgetCalls.load() == 0,
          "read-only: exited by the time its budget timer ran, so no timeout");
    CHECK(parsed(*b).outcome == CliOutcome::Ok, "read-only: its real result is delivered");
    CHECK(c->result.end == ProcessEnd::Exited && c->result.exitCode == 0 && !c->result.hardCapHit &&
              !c->result.killedForTimeout,
          "mutating: exited by the time its hard-cap timer ran, so not terminated");
    CHECK(parsed(*c).outcome == CliOutcome::Ok, "mutating: its real result is delivered");
    CHECK_EQ(runner.runningCount(), 0, "nothing left running");
    mock::killLeftovers();
}

void testTwoRunnersOneDirectory() {
    g_context = "two-runners";
    std::string out = mock::newDir("out");
    int ok = 0, total = 0;
    for (int i = 0; i < 4; i++) {
        // Each runner numbers its tokens from 1, and both start in the same
        // millisecond: the output file names must still differ.
        ProcessRunner first, second;
        ProcessSpec spec = scriptSpec("/bin/echo", BudgetPolicy::ReportAtBudget);
        spec.output = OutputTarget::Files;
        spec.outputDirectory = out;
        auto a = startRun(first, spec);
        auto b = startRun(second, spec);
        total += 2;
        if (wait(a) && a->result.end == ProcessEnd::Exited) ok++;
        if (wait(b) && b->result.end == ProcessEnd::Exited) ok++;
    }
    CHECK_EQ(ok, total, "two runners in one process never collide on an output file name");
    CHECK(mock::listDir(out).empty(), "every output file was removed");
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

void testStaleOutputSwept(ProcessRunner &runner) {
    g_context = "stale-output";
    std::string out = mock::newDir("out");
    pid_t dead = deadPid();
    CHECK(dead > 0 && mock::pidGone(dead), "a pid that no longer exists");
    const std::string d = std::to_string(dead), me = std::to_string(getpid());
    const std::vector<std::string> stale = {"intake-" + d + "-1-1700000000000.out",
                                            "intake-" + d + "-1-1700000000000.err"};
    const std::vector<std::string> kept = {
        "intake-" + me + "-999999-1.out", // this process
        "intake-1-1-1.out",               // launchd: alive (EPERM)
        "intake-" + d + "-x-1.out",       // not an output file name
        "intake-" + d + "-1-1.out.bak",
        "notes.txt",
    };
    for (const std::string &name : stale) mock::writeFile(out + "/" + name, "x");
    for (const std::string &name : kept) mock::writeFile(out + "/" + name, "x");
    const std::string dirNamedLikeOne = out + "/intake-" + d + "-2-1.out";
    mkdir(dirNamedLikeOne.c_str(), 0700);

    ProcessSpec spec = scriptSpec("/bin/echo", BudgetPolicy::ReportAtBudget);
    spec.output = OutputTarget::Files;
    spec.outputDirectory = out;
    auto run = runToEnd(runner, spec);
    CHECK(run->result.end == ProcessEnd::Exited && run->result.exitCode == 0, "the call ran");
    bool staleGone = true, othersKept = true;
    for (const std::string &name : stale) staleGone = staleGone && !mock::fileExists(out + "/" + name);
    for (const std::string &name : kept) othersKept = othersKept && mock::fileExists(out + "/" + name);
    CHECK(staleGone, "output files of a process that no longer exists are deleted");
    CHECK(othersKept && mock::fileExists(dirNamedLikeOne), "everything else is kept");
}

// B8: a detached call (execute runs) with a caller-named stdout file and
// stderr to /dev/null. The spawn report comes first, with the pid, the
// child's start time and the paths; the child outlives the ProcessRunner
// object, is never signalled (closeReadLane, cancelReadLane), is reaped
// when it exits (no zombie), and its named file is read but kept.
void testDetachedSurvivesRunner(const std::string &scripts) {
    g_context = "detached";
    std::string out = mock::newDir("out");
    std::string script = writeScript(scripts, "detached.sh",
                                     "echo noise-on-stderr >&2\n"
                                     "sleep 1\n"
                                     "echo '{\"ok\":true,\"data\":[],\"errors\":[]}'\n");
    ProcessSpec spec = scriptSpec(script, BudgetPolicy::Unbounded);
    spec.output = OutputTarget::Files;
    spec.outputDirectory = out;
    spec.stdoutFileName = "execute-20261116-101500-123.json";
    spec.stderrToDevNull = true;
    spec.limits.budgetSeconds = 0.1;  // never applies to Unbounded
    spec.limits.hardCapSeconds = 0.1;

    struct Detached {
        dispatch_semaphore_t spawned = dispatch_semaphore_create(0);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        std::atomic<int> order{0};
        int spawnOrder = 0, completionOrder = 0;
        intake::ProcessSpawnInfo info;
        ProcessResult result;
    };
    auto d = std::make_shared<Detached>();
    auto runner = std::make_unique<ProcessRunner>();
    runner->start(
        spec, g_callbacks,
        [d](const intake::ProcessSpawnInfo &info) {
            d->info = info;
            d->spawnOrder = ++d->order;
            dispatch_semaphore_signal(d->spawned);
        },
        nullptr,
        [d](ProcessResult &&r) {
            d->result = std::move(r);
            d->completionOrder = ++d->order;
            dispatch_semaphore_signal(d->done);
        });
    CHECK(dispatch_semaphore_wait(d->spawned, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0,
          "the spawn is reported");
    const pid_t pid = d->info.pid;
    intake::ProcessStartTime now;
    CHECK(pid > 0 && d->info.startTimeKnown && intake::readProcessStartTime(pid, now) && now == d->info.startTime,
          "with the pid and its start time");
    CHECK(d->info.stdoutPath == out + "/execute-20261116-101500-123.json" && d->info.stderrPath.empty(),
          "stdout to the named file, stderr to /dev/null (no path)");
    CHECK_EQ(runner->cancelReadLane(), 0, "cancelReadLane signals nothing");
    CHECK_EQ(runner->closeReadLane(), 0, "closeReadLane signals nothing");
    runner.reset();
    CHECK(::kill(pid, 0) == 0, "the child outlives the runner object");
    CHECK(dispatch_semaphore_wait(d->done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0,
          "its completion still arrives");
    const ProcessResult &r = d->result;
    CHECK(d->spawnOrder == 1 && d->completionOrder == 2, "the spawn report came before the completion");
    CHECK(r.end == ProcessEnd::Exited && r.exitCode == 0 && !r.budgetExceeded && !r.killedForTimeout &&
              !r.cancelled && r.elapsedSeconds >= 0.9,
          "it ran to the end, never signalled, no budget");
    CHECK(r.stdoutData.find("\"ok\":true") != std::string::npos && r.stderrData.empty(),
          "stdout read from the named file; stderr went nowhere");
    CHECK(r.stdoutPath == d->info.stdoutPath && r.stderrPath.empty(), "the result names the kept file");
    int status = 0;
    CHECK(waitpid(pid, &status, WNOHANG) == -1 && errno == ECHILD, "reaped: no zombie");
    CHECK(mock::listDir(out) == std::vector<std::string>{"execute-20261116-101500-123.json"},
          "the named file is kept, nothing else was made");
    if (::kill(pid, 0) == 0) ::kill(pid, SIGKILL);  // never needed when the checks pass
}

// Caller-named files: never overwritten, and plain names only.
void testCallerNamedRefusals(ProcessRunner &runner) {
    g_context = "caller-named";
    std::string out = mock::newDir("out");
    mock::writeFile(out + "/execute-taken.json", "someone else's");
    ProcessSpec spec = scriptSpec("/bin/echo", BudgetPolicy::Unbounded);
    spec.output = OutputTarget::Files;
    spec.outputDirectory = out;
    spec.stdoutFileName = "execute-taken.json";
    auto run = runToEnd(runner, spec);
    CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnStage == "output file" &&
              run->result.spawnErrno == EEXIST,
          "an existing name: not spawned (EEXIST)");
    CHECK(mock::readFile(out + "/execute-taken.json") == "someone else's", "and the file is untouched");
    for (const char *bad : {"../escape.json", "a/b.json", ".", ".."}) {
        spec.stdoutFileName = bad;
        run = runToEnd(runner, spec);
        CHECK(run->result.end == ProcessEnd::SpawnFailed && run->result.spawnErrno == EINVAL,
              (std::string("not a plain file name: ") + bad).c_str());
    }
    CHECK(mock::listDir(out) == std::vector<std::string>{"execute-taken.json"}, "nothing was created");
}

// The runner's dead-creator sweep matches only its own generated names: a
// live detached run's output and run file (execute-*) are never deleted.
void testSweepKeepsRunFiles() {
    g_context = "sweep-keeps-runs";
    std::string out = mock::newDir("out");
    pid_t dead = deadPid();
    const std::string staleName = "intake-" + std::to_string(dead) + "-1-1700000000000.out";
    mock::writeFile(out + "/" + staleName, "x");
    for (const char *name : {"execute-20261116-101500-123.json", "execute-20261116-101500-123.run",
                             "execute-20261116-101500-123.tmp"}) {
        mock::writeFile(out + "/" + name, "run");
    }
    ProcessRunner fresh;  // its first Files call into `out` sweeps
    ProcessSpec spec = scriptSpec("/bin/echo", BudgetPolicy::ReportAtBudget);
    spec.output = OutputTarget::Files;
    spec.outputDirectory = out;
    auto run = runToEnd(fresh, spec);
    CHECK(run->result.end == ProcessEnd::Exited, "the call ran");
    CHECK(!mock::fileExists(out + "/" + staleName), "a dead creator's generated output is swept");
    CHECK(mock::fileExists(out + "/execute-20261116-101500-123.json") &&
              mock::fileExists(out + "/execute-20261116-101500-123.run") &&
              mock::fileExists(out + "/execute-20261116-101500-123.tmp"),
          "execute run files are never swept by the runner");
}

// A lane over a queue, as far as the runner uses one.
class QueueLane final : public jl::Lane {
public:
    explicit QueueLane(dispatch_queue_t queue) : queue_(queue) {}
    void post(jl::Task t) override {
        posted++;
        dispatch_async(queue_, ^{ t(); });
    }
    void runAndWait(jl::Task) override { abort(); }
    jl::TimerToken after(jl::Millis, jl::Task) override { abort(); }
    void dropPending() override { abort(); }
    void suspend() override { abort(); }
    void resume() override { abort(); }
    bool waitIdle(jl::Millis) override { abort(); }
    std::atomic<int> posted{0};

private:
    dispatch_queue_t queue_;
};

// ProcessService::start: the reports run on the lane, in order; without one
// on the main thread.
void testLane(ProcessRunner &runner, const std::string &scripts) {
    g_context = "lane";
    static char key;
    dispatch_queue_t queue = dispatch_queue_create("intake.tests.lane", DISPATCH_QUEUE_SERIAL);
    dispatch_queue_set_specific(queue, &key, &key, nullptr);
    struct Reports {
        std::string order;
        bool allThere = true;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        ProcessResult result;
    };
    intake::ProcessService &service = runner;
    const std::string script = writeScript(scripts, "lane", "sleep 1\necho out\n");
    const auto start = [&](std::shared_ptr<jl::Lane> lane, bool (*there)()) {
        auto reports = std::make_shared<Reports>();
        ProcessSpec spec = scriptSpec(script, BudgetPolicy::ReportAtBudget);
        spec.limits.budgetSeconds = 0.2;
        const auto note = [reports, there](char c) {
            reports->order += c;
            reports->allThere = reports->allThere && there();
        };
        CHECK(service.start(
                  spec, std::move(lane), [note](const intake::ProcessSpawnInfo &) { note('s'); },
                  [note](std::int64_t) { note('b'); },
                  [note, reports](ProcessResult &&r) {
                      note('c');
                      reports->result = std::move(r);
                      dispatch_semaphore_signal(reports->done);
                  }) != 0,
              "a token");
        return reports;
    };
    auto lane = std::make_shared<QueueLane>(queue);
    auto onLane = start(lane, [] { return dispatch_get_specific(&key) != nullptr; });
    CHECK(dispatch_semaphore_wait(onLane->done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0, "completes");
    CHECK(onLane->order == "sbc" && onLane->allThere && lane->posted == 3, "three reports on the lane, in order");
    CHECK(onLane->result.exitCode == 0 && onLane->result.stdoutData == "out\n", "with the result");

    auto onMain = start(nullptr, [] { return [NSThread isMainThread] == YES; });
    const Clock::time_point begin = Clock::now();
    while (onMain->order.find('c') == std::string::npos && mock::secondsSince(begin) < 20) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    }
    CHECK(onMain->order == "sbc" && onMain->allThere, "without a lane on the main thread");
}

void testFdsMode(ProcessRunner &runner) {
    g_context = "fds";
    // Descriptors this process leaves inheritable on purpose.
    int extra[3];
    for (int &fd : extra) fd = ::open("/dev/null", O_RDONLY);
    CHECK(extra[0] > 2 && extra[1] > 2 && extra[2] > 2, "extra inheritable descriptors open");

    std::string state = mock::setupState();
    mock::setMode(state, "status", "fds");
    for (OutputTarget target : {OutputTarget::Pipes, OutputTarget::Files}) {
        ProcessSpec spec = mockSpec(state, {"status", "--json"},
                                    target == OutputTarget::Files ? BudgetPolicy::ReportAtBudget
                                                                  : BudgetPolicy::KillAtBudget,
                                    target);
        if (target == OutputTarget::Files) spec.outputDirectory = mock::newDir("out");
        auto run = runToEnd(runner, spec);
        intake::EnvelopeResult env = parsed(*run);
        const jl::Json *fds = env.data.find("fds");
        const std::string shown = fds ? jl::writeJson(*fds) : "none";
        const bool only012 = shown == "[0,1,2]";
        CHECK(env.outcome == CliOutcome::Ok && only012,
              target == OutputTarget::Pipes ? "pipes: the child has only 0, 1, 2 open"
                                            : "files: the child has only 0, 1, 2 open");
        if (!only012) printf("  child fds: %s\n", shown.c_str());
    }
    for (int fd : extra) ::close(fd);
}

void testConcurrent(ProcessRunner &runner) {
    g_context = "concurrent";
    std::string state = mock::setupState();
    std::vector<std::shared_ptr<Run>> runs;
    for (int i = 0; i < 6; i++) runs.push_back(startRun(runner, mockSpec(state, {"status", "--json"})));
    int ok = 0;
    for (auto &run : runs) {
        if (wait(run) && parsed(*run).outcome == CliOutcome::Ok) ok++;
    }
    CHECK_EQ(ok, 6, "six concurrent calls all complete with Ok");
}

} // anonymous namespace

int main(void) {
    @autoreleasepool {
        // Construct the sweep's statics before registering it, so they
        // outlive the atexit handler.
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_callbacks = dispatch_queue_create("intake.tests.callbacks", DISPATCH_QUEUE_SERIAL);
        ProcessRunner runner;
        std::string scripts = mock::newDir("scripts");

        // Warm-up: GCD's kqueue, Foundation and the helpers open what they
        // keep open before the descriptor baseline is taken.
        {
            std::string state = mock::setupState();
            runToEnd(runner, mockSpec(state, {"version", "--json"}));
            ProcessSpec files = mockSpec(state, {"version", "--json"}, BudgetPolicy::ReportAtBudget,
                                         OutputTarget::Files);
            files.outputDirectory = mock::newDir("out");
            runToEnd(runner, files);
            mock::listDir(files.outputDirectory);
        }
        std::vector<int> fdsBefore = mock::openFds();

        testPipesBasic(runner);
        testFilesOutput(runner);
        testSpawnFailures(runner, scripts);
        testExitStatuses(runner, scripts);
        testHangKilledAtBudget(runner);
        testSigtermIgnoredEscalates(runner, scripts);
        testOrphanHoldingStdout(runner, scripts);
        testBig(runner);
        testNoise(runner);
        testSlowMutatingCompletes(runner);
        testHardCap(runner);
        testHardCapKillsTheGroup(runner, scripts);
        testUnbounded(runner);
        testReportOnly(runner);
        testCancelReadLane(runner);
        testClosedReadLane();
        testAbandonUnkillable();
        testKillDefaults();
        testCancelSigtermFirst(false);
        testCancelSigtermFirst(true);
        testCancelDuringBudgetKill();
        testTimerRacingExit(scripts);
        testTwoRunnersOneDirectory();
        testStaleOutputSwept(runner);
        testDetachedSurvivesRunner(scripts);
        testCallerNamedRefusals(runner);
        testSweepKeepsRunFiles();
        testLane(runner, scripts);
        testFdsMode(runner);
        testConcurrent(runner);

        g_context = "teardown";
        CHECK_EQ(runner.runningCount(), 0, "no process left running");
        std::vector<int> fdsAfter = mock::openFds();
        CHECK(!fdsBefore.empty(), "descriptor list available");
        CHECK(fdsAfter == fdsBefore, "the same descriptors are open before and after");
        if (fdsAfter != fdsBefore) {
            printf("  closed since the baseline: %s; opened since: %s\n",
                   mock::fdsMissingFrom(fdsBefore, fdsAfter).c_str(),
                   mock::fdsMissingFrom(fdsAfter, fdsBefore).c_str());
        }
        int status = 0;
        CHECK(waitpid(-1, &status, WNOHANG) == -1 && errno == ECHILD, "no child left, zombie or alive");

        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
