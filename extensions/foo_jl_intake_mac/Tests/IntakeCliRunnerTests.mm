//
//  IntakeCliRunnerTests.mm
//  foo_jl_intake_mac
//
//  End-to-end CLI calls through IntakeCliRunner against
//  Tests/mock-cli/intake-mock: every mock mode mapped to its outcome and
//  error scope, the zero-id invariant (nothing reaches the mock: calls.log
//  stays as setup left it), literal argument passing, the command classes
//  and the budget policy and output target each one gets (doc 03 v1.2
//  "Timeouts"), income, command feature detection from `version`, the v1.2
//  legal source statuses against the CLI 0.2.1 rules, and the E_NO_CLI
//  configurations, the bundled CLI's own texts among them. Each case gets a
//  fresh mock state.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm src/Core/IntakeEnvelope.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeProcess.mm src/Core/IntakeLog.mm src/Core/IntakeSemver.mm
// TEST_DEPS: src/Core/IntakeCapabilities.mm src/Core/IntakeSettingsParse.mm
// TEST_DEPS: src/Core/IntakeCliChoice.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeCapabilities.h"
#include "../src/Core/IntakeCliChoice.h"
#include "../src/Core/IntakeCliRunner.h"
#include "../src/Core/IntakeErrorMap.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <atomic>
#include <cstring>
#include <memory>
#include <tuple>
#include <sys/xattr.h>

using intake::CliCommand;
using intake::CliOutcome;
using intake::CliRequest;
using intake::CliResult;
using intake::CommandClass;
using intake::ErrorScope;

namespace {

dispatch_queue_t g_callbacks;
std::string g_noBunDir; // an empty directory: no bun is ever found by accident

struct CliRun {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    std::atomic<int> budgetCalls{0};
    std::atomic<int> timeoutReports{0}; // CliBudgetEvent::Timeout
    std::atomic<int> laneReleases{0};   // CliBudgetEvent::LaneRelease
    std::atomic<int> completions{0};
    bool started = false;
    std::string refusal;
    CliResult result;
};

intake::CliConfig mockConfig(const std::string &state) {
    intake::CliConfig config;
    config.cliPath = mock::mockPath();
    config.bunSearchDirs = {g_noBunDir};
    config.baseEnvironment = mock::mockEnv(state);
    config.cliVersion = "0.3.0"; // what the mock's default version reports
    return config;
}

intake::CliRunOptions testOptions(double budget = 10) {
    intake::CliRunOptions options;
    options.limits.budgetSeconds = budget;
    options.limits.termGraceSeconds = 0.5;
    options.limits.killGraceSeconds = 0.5;
    options.limits.drainGraceSeconds = 0.3;
    options.limits.hardCapSeconds = 60;
    options.outputDirectory = mock::newDir("out");
    return options;
}

std::shared_ptr<CliRun> runCli(intake::ProcessRunner &runner, const intake::CliConfig &config,
                               const CliRequest &request, const intake::CliRunOptions &options) {
    auto run = std::make_shared<CliRun>();
    run->started = intake::startCliCommand(
        runner, config, request, options, g_callbacks,
        [run](intake::CliBudgetEvent event) {
            run->budgetCalls++;
            if (event == intake::CliBudgetEvent::Timeout) run->timeoutReports++;
            else run->laneReleases++;
        },
        [run](CliResult &&r) {
            run->result = std::move(r);
            run->completions++;
            if (run->result.process.pid > 0) {
                mock::trackGroup(run->result.process.pid, run->result.process.pid);
            }
            dispatch_semaphore_signal(run->done);
        },
        &run->refusal);
    if (run->started &&
        dispatch_semaphore_wait(run->done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) != 0) {
        printf("  (no completion within 20 s)\n");
    }
    return run;
}

CliRequest request(CliCommand command, std::vector<std::string> ids = {}) {
    CliRequest r;
    r.command = command;
    r.ids = std::move(ids);
    return r;
}

bool hasCode(const CliResult &r, const std::string &code) {
    for (const intake::CliError &e : r.envelope.errors) {
        if (e.code == code) return true;
    }
    return false;
}

std::vector<std::string> ids(const CliResult &r) {
    return intake::idsInData(r.envelope.data);
}

// Drains g_callbacks, so any completion that was queued has run.
void flushCallbacks() {
    dispatch_sync(g_callbacks, ^{});
}

// Completions of `runs` so far; flushes g_callbacks first, so a completion a
// refused call queued by mistake is counted too.
int completionsAfterFlush(const std::vector<std::shared_ptr<CliRun>> &runs) {
    flushCallbacks();
    int n = 0;
    for (const auto &run : runs) n += run->completions.load();
    return n;
}

bool under(const std::string &path, const std::string &dir) {
    return !path.empty() && path.rfind(dir + "/", 0) == 0;
}

// --- tests ---

void testVersionAndStatus(intake::ProcessRunner &runner) {
    g_context = "version-status";
    std::string state = mock::setupState();
    CHECK(!state.empty(), "mock state set up");
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Version), testOptions());
    CHECK(run->started, "version started");
    CHECK(run->result.envelope.outcome == CliOutcome::Ok, "version: Ok");
    CHECK(run->result.commandClass == CommandClass::ReadOnly, "version: read-only class");
    NSDictionary *data = run->result.envelope.data;
    CHECK([data isKindOfClass:[NSDictionary class]] && [data[@"cli"] isEqual:@"0.3.0"] &&
              [data[@"schema"] isEqual:@1] && [data[@"commands"] isKindOfClass:[NSArray class]],
          "version data: cli 0.3.0, schema 1, a commands array");

    run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Ok, "status: Ok");
    CHECK_EQ(ids(run->result).size(), 16, "status: 16 roots");
    CHECK(mock::lastLine(mock::callsLog(state)) == "status\t--json", "status argv as expected");

    CliRequest filtered = request(CliCommand::Status);
    filtered.filters = {{"status", "proposed"}};
    run = runCli(runner, mockConfig(state), filtered, testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && ids(run->result).size() == 4,
          "status --filter status=proposed: the 4 proposed roots");

    // Contract v1.2 pins `id` (CR-004.5); an unknown key is the CLI's
    // per-command E_BAD_ARGS, never an unusable CLI (E_NO_CLI).
    filtered.filters = {{"id", "itk_0000000a"}};
    run = runCli(runner, mockConfig(state), filtered, testOptions());
    std::vector<std::string> one = ids(run->result);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && one.size() == 1 && one[0] == "itk_0000000a",
          "status --filter id=...: that root only");
    filtered.filters = {{"nokey", "x"}};
    run = runCli(runner, mockConfig(state), filtered, testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed && hasCode(run->result, "E_BAD_ARGS") &&
              !hasCode(run->result, "E_NO_CLI") && run->result.process.exitCode == 2,
          "status --filter with an unknown key: E_BAD_ARGS, exit 2");
}

struct ModeCase {
    const char *mode;
    CliOutcome outcome;
    const char *code; // expected error code, or nullptr for none
    ErrorScope scope;
    double budget;
};

void testStatusModes(intake::ProcessRunner &runner) {
    const ModeCase cases[] = {
        {"exit2", CliOutcome::Failed, "E_INTERNAL", ErrorScope::PerCommand, 10},
        {"exit2 E_NO_RULES", CliOutcome::Failed, "E_NO_RULES", ErrorScope::ProviderInert, 10},
        {"partial", CliOutcome::Partial, "E_PARSE", ErrorScope::PerCommand, 10},
        {"garbage", CliOutcome::NoCli, "E_NO_CLI", ErrorScope::ProviderInert, 10},
        {"empty", CliOutcome::NoCli, "E_NO_CLI", ErrorScope::ProviderInert, 10},
        {"bare-array", CliOutcome::NoCli, "E_NO_CLI", ErrorScope::ProviderInert, 10},
        {"noise", CliOutcome::Ok, nullptr, ErrorScope::PerCommand, 10},
        {"hang", CliOutcome::Timeout, "E_CLI_TIMEOUT", ErrorScope::ProviderInert, 0.3},
        {"slow 2", CliOutcome::Timeout, "E_CLI_TIMEOUT", ErrorScope::ProviderInert, 0.3},
        {"big", CliOutcome::Ok, nullptr, ErrorScope::PerCommand, 10},
        {"unknown-code", CliOutcome::Failed, "E_MOCK_UNKNOWN_CODE", ErrorScope::PerCommand, 10},
        {"fds", CliOutcome::Ok, nullptr, ErrorScope::PerCommand, 10},
    };
    for (const ModeCase &c : cases) {
        g_context = std::string("status mode ") + c.mode;
        std::string state = mock::setupState();
        mock::setMode(state, "status", c.mode);
        auto run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions(c.budget));
        mock::trackHangPids(state);
        const CliResult &r = run->result;
        CHECK(r.envelope.outcome == c.outcome, "outcome");
        if (r.envelope.outcome != c.outcome) {
            printf("  got %s (%s)\n", intake::cliOutcomeName(r.envelope.outcome), r.envelope.detail.c_str());
        }
        if (c.code) {
            CHECK(hasCode(r, c.code), "error code");
        } else {
            CHECK(r.envelope.errors.empty(), "no errors");
        }
        CHECK(intake::resultScope(CliCommand::Status, r.envelope) == c.scope, "scope");
        if (c.outcome == CliOutcome::Timeout) {
            CHECK(run->budgetCalls.load() == 1 && run->timeoutReports.load() == 1, "E_CLI_TIMEOUT reported once");
            CHECK(r.process.elapsedSeconds < 0.3 + 0.5 + 0.3 + 2.0, "killed promptly");
        }
    }
    mock::killLeftovers();

    // A few results in detail.
    g_context = "status mode details";
    std::string state = mock::setupState();
    mock::setMode(state, "status", "partial");
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions());
    CHECK_EQ(ids(run->result).size(), 16, "partial: the successful subset is kept");

    state = mock::setupState();
    mock::setMode(state, "status", "unknown-code");
    run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.errors.size() == 1 &&
              intake::renderError(run->result.envelope.errors[0]) ==
                  "mock: an error code no consumer knows (" + state + "/root)",
          "unknown code rendered from msg and path");

    state = mock::setupState();
    mock::setMode(state, "status", "big");
    run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions());
    CHECK(ids(run->result).size() > 1000, "big: every row parsed");

    state = mock::setupState();
    mock::setMode(state, "status", "fds");
    run = runCli(runner, mockConfig(state), request(CliCommand::Status), testOptions());
    NSDictionary *fds = run->result.envelope.data;
    CHECK([fds isKindOfClass:[NSDictionary class]] && [fds[@"fds"] isEqual:(@[@0, @1, @2])],
          "fds: only 0, 1, 2 in the child");
}

void testInventoryScopes(intake::ProcessRunner &runner) {
    g_context = "scopes";
    std::string state = mock::setupState();
    mock::setMode(state, "version", "exit2 E_NO_RULES");
    mock::setMode(state, "collections", "exit2 E_NO_RULES");
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Version), testOptions());
    CHECK(intake::resultScope(CliCommand::Version, run->result.envelope) == ErrorScope::ProviderInert,
          "E_NO_RULES on version: provider inert");
    run = runCli(runner, mockConfig(state), request(CliCommand::Collections), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed &&
              intake::resultScope(CliCommand::Collections, run->result.envelope) == ErrorScope::PerCommand,
          "E_NO_RULES on collections: per command");

    mock::setMode(state, "propose", "exit2");
    run = runCli(runner, mockConfig(state), request(CliCommand::Propose, {"itk_0000000b"}), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed && hasCode(run->result, "E_INTERNAL") &&
              intake::resultScope(CliCommand::Propose, run->result.envelope) == ErrorScope::PerCommand,
          "E_INTERNAL from propose: an ordinary per-command failure");
}

void testMutatingCalls(intake::ProcessRunner &runner) {
    g_context = "mutating";
    std::string state = mock::setupState();
    intake::CliRunOptions options = testOptions();

    // A real partial: one root proposed, the single refused (no target for
    // the singles slot). The compilation gets a [Compilations] target from
    // CLI 0.3.0 (amendment 003), so it is proposed too.
    auto run = runCli(runner, mockConfig(state),
                      request(CliCommand::Propose, {"itk_0000000b", "itk_00000015", "itk_00000019"}), options);
    const CliResult &p = run->result;
    CHECK(p.commandClass == CommandClass::Mutating, "propose: mutating class");
    CHECK(p.envelope.outcome == CliOutcome::Partial, "propose: partial");
    std::vector<std::string> got = ids(p);
    CHECK(got.size() == 2 && got[0] == "itk_0000000b" && got[1] == "itk_00000015",
          "success per root: b and the compilation are in data");
    CHECK(p.envelope.errors.size() == 1 && p.envelope.errors[0].code == "E_NO_TARGET" &&
              p.envelope.errors[0].hasPath &&
              p.envelope.errors[0].path == state + "/root/income/shop/Loose Tracks" &&
              p.envelope.errors[0].msg == "cannot propose: singles slot pending",
          "the refusal keeps its code, message and path");
    CHECK(mock::listDir(options.outputDirectory).empty(), "output files removed after reading");

    // "[A & B]" reaches the CLI byte for byte.
    CliRequest assign = request(CliCommand::Assign, {"itk_0000000e"});
    assign.collection = "[A & B]";
    run = runCli(runner, mockConfig(state), assign, options);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok, "assign: Ok");
    CHECK(mock::lastLine(mock::callsLog(state)) ==
              "assign\titk_0000000e\t--collection\t[A & B]\t--by\tuser\t--json",
          "assign argv reached the mock literally");
    NSArray *rows = run->result.envelope.data;
    CHECK([rows isKindOfClass:[NSArray class]] && rows.count == 1 &&
              [rows[0][@"target_collection"] isEqual:@"[A & B]"],
          "the CLI saw the collection name unchanged");

    CliRequest reject = request(CliCommand::Reject, {"itk_0000000a"});
    reject.reason = "dup of 'x' & $(y) *";
    run = runCli(runner, mockConfig(state), reject, options);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok, "reject: Ok");
    CHECK(mock::lastLine(mock::callsLog(state)) ==
              "reject\titk_0000000a\t--reason\tdup of 'x' & $(y) *\t--json",
          "reject reason passed literally, no shell");

    run = runCli(runner, mockConfig(state), request(CliCommand::Execute, {"itk_00000010"}), options);
    CHECK(run->result.commandClass == CommandClass::Detached, "execute: detached class");
    got = ids(run->result);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && got.size() == 1 && got[0] == "itk_00000010",
          "execute: Ok");

    run = runCli(runner, mockConfig(state), request(CliCommand::Resume, {"itk_00000011"}), options);
    CHECK(mock::lastLine(mock::callsLog(state)) == "execute\titk_00000011\t--resume\t--json",
          "resume argv");
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && ids(run->result).size() == 1, "resume: Ok");

    CliRequest gcDry = request(CliCommand::Gc, {"itk_00000012"});
    gcDry.dryRun = true;
    run = runCli(runner, mockConfig(state), gcDry, options);
    CHECK(mock::lastLine(mock::callsLog(state)) == "gc\titk_00000012\t--dry-run\t--json", "gc --dry-run argv");
    CHECK(run->result.commandClass == CommandClass::Mutating && run->result.envelope.outcome == CliOutcome::Ok,
          "gc --dry-run: mutating class, Ok");
    run = runCli(runner, mockConfig(state), request(CliCommand::Gc, {"itk_00000012"}), options);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && ids(run->result).size() == 1, "gc one root: Ok");

    CHECK(mock::listDir(options.outputDirectory).empty(), "no output file left behind");
}

void testSlowMutatingReportsThenCompletes(intake::ProcessRunner &runner) {
    g_context = "slow-mutating";
    std::string state = mock::setupState();
    mock::setMode(state, "approve", "slow 1");
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Approve, {"itk_0000000d"}),
                      testOptions(0.3));
    CHECK(run->budgetCalls.load() == 1 && run->timeoutReports.load() == 1, "E_CLI_TIMEOUT reported at the budget");
    CHECK(run->result.process.budgetExceeded && !run->result.process.killedForTimeout,
          "kept running past the budget");
    std::vector<std::string> got = ids(run->result);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && got.size() == 1 && got[0] == "itk_0000000d",
          "the real result arrived after the timeout report");
}

// The policy and output target startCliCommand picks for each class.
void testClassPolicies(intake::ProcessRunner &runner) {
    g_context = "budget-events";
    // Doc 03 v1.2: E_CLI_TIMEOUT at 10 s for every command but execute,
    // classified by command whatever its flags (doc 04 "Timeouts" table).
    CHECK(intake::budgetEventFor(CommandClass::ReadOnly) == intake::CliBudgetEvent::Timeout &&
              intake::budgetEventFor(CommandClass::Mutating) == intake::CliBudgetEvent::Timeout,
          "read-only and mutating (dry runs included): E_CLI_TIMEOUT");
    CHECK(intake::budgetEventFor(CommandClass::ExecuteDryRun) == intake::CliBudgetEvent::LaneRelease,
          "execute and resume dry runs: a lane release, never E_CLI_TIMEOUT");

    g_context = "class-policies";
    std::string state = mock::setupState();
    // Execute is never killed: every limit far below its run time (risk 2).
    mock::setMode(state, "execute", "slow 1");
    intake::CliRunOptions options = testOptions(0.3);
    options.limits.hardCapSeconds = 0.3;
    options.limits.killGraceSeconds = 0.1;
    options.keepOutputFiles = true;
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Execute, {"itk_00000010"}), options);
    const CliResult &e = run->result;
    CHECK(e.commandClass == CommandClass::Detached, "execute: detached");
    CHECK(run->budgetCalls.load() == 0 && !e.process.budgetExceeded && !e.process.killedForTimeout &&
              !e.process.hardCapHit,
          "execute: no budget report, never signalled, no hard cap");
    CHECK(e.process.end == intake::ProcessEnd::Exited && e.process.elapsedSeconds >= 0.95,
          "execute: ran its full second");
    std::vector<std::string> got = ids(e);
    CHECK(e.envelope.outcome == CliOutcome::Ok && got.size() == 1 && got[0] == "itk_00000010", "execute: Ok");
    CHECK(under(e.process.stdoutPath, options.outputDirectory) &&
              under(e.process.stderrPath, options.outputDirectory),
          "execute: stdout and stderr went to files in the output directory");
    CHECK(mock::readFile(e.process.stdoutPath) == e.process.stdoutData, "execute: the result is the file");

    // Mutating calls write to files too (no SIGPIPE after a quit). A normal
    // budget from here on: a slow machine must not turn these into timeouts.
    intake::CliRunOptions keep = testOptions();
    keep.keepOutputFiles = true;
    run = runCli(runner, mockConfig(state), request(CliCommand::Approve, {"itk_0000000d"}), keep);
    CHECK(run->result.commandClass == CommandClass::Mutating && run->result.envelope.outcome == CliOutcome::Ok,
          "approve: mutating, Ok");
    CHECK(under(run->result.process.stdoutPath, keep.outputDirectory),
          "approve: stdout went to a file in the output directory");

    // Read-only calls use pipes: no file even when files would be kept.
    run = runCli(runner, mockConfig(state), request(CliCommand::Status), keep);
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && run->result.process.stdoutPath.empty() &&
              run->result.process.stdoutEOF,
          "status: read through pipes, no output file");
}

// Doc 03 v1.2 "Timeouts": a mutating command is classified by command,
// whatever its flags, so a dry run is never killed at the budget. gc
// --dry-run gets the mutating policy (reported, killed only at the hard
// cap); execute --dry-run is reported and never killed, not even at the
// hard cap. Both outlive the budget here and must still deliver their real
// result: this fails if either were killed at the budget.
void testDryRunsNotKilledAtBudget(intake::ProcessRunner &runner) {
    g_context = "dry-run-gc";
    std::string state = mock::setupState();
    mock::setMode(state, "gc", "slow 1");
    intake::CliRunOptions options = testOptions(0.3);
    options.keepOutputFiles = true;
    CliRequest gc = request(CliCommand::Gc, {"itk_00000012"});
    gc.dryRun = true;
    auto run = runCli(runner, mockConfig(state), gc, options);
    const CliResult &g = run->result;
    CHECK(mock::lastLine(mock::callsLog(state)) == "gc\titk_00000012\t--dry-run\t--json", "gc --dry-run argv");
    CHECK(g.commandClass == CommandClass::Mutating, "gc --dry-run: mutating class");
    CHECK(run->budgetCalls.load() == 1 && run->timeoutReports.load() == 1,
          "gc --dry-run: E_CLI_TIMEOUT reported at the budget (classified by command)");
    CHECK(g.process.budgetExceeded && !g.process.killedForTimeout && !g.process.hardCapHit,
          "gc --dry-run: ran past the budget, never signalled");
    std::vector<std::string> got = ids(g);
    CHECK(g.envelope.outcome == CliOutcome::Ok && got.size() == 1 && got[0] == "itk_00000012",
          "gc --dry-run: the real result arrived after the timeout report");
    CHECK(under(g.process.stdoutPath, options.outputDirectory), "gc --dry-run output went to a file");

    g_context = "dry-run-execute";
    state = mock::setupState();
    mock::setMode(state, "execute", "slow 1");
    options = testOptions(0.3);
    options.limits.hardCapSeconds = 0.3; // no hard cap applies to execute
    options.limits.killGraceSeconds = 0.1;
    options.keepOutputFiles = true;
    CliRequest dry = request(CliCommand::Execute, {"itk_00000010"});
    dry.dryRun = true;
    run = runCli(runner, mockConfig(state), dry, options);
    const CliResult &e = run->result;
    CHECK(mock::lastLine(mock::callsLog(state)) == "execute\titk_00000010\t--dry-run\t--json",
          "execute --dry-run argv");
    CHECK(e.commandClass == CommandClass::ExecuteDryRun, "execute --dry-run: its own class");
    CHECK(run->budgetCalls.load() == 1 && run->laneReleases.load() == 1 && run->timeoutReports.load() == 0,
          "execute --dry-run: a lane release at the budget, no E_CLI_TIMEOUT (doc 03 excepts execute)");
    CHECK(e.process.budgetExceeded && !e.process.killedForTimeout && !e.process.hardCapHit,
          "execute --dry-run: never signalled, no hard cap");
    CHECK(e.process.end == intake::ProcessEnd::Exited && e.process.elapsedSeconds >= 0.95,
          "execute --dry-run: ran its full second");
    got = ids(e);
    CHECK(e.envelope.outcome == CliOutcome::Ok && got.size() == 1 && got[0] == "itk_00000010",
          "execute --dry-run: the real result arrived");
    NSArray *rows = e.envelope.data;
    NSDictionary *row = [rows isKindOfClass:[NSArray class]] && rows.count == 1 ? rows[0] : nil;
    CHECK([row isKindOfClass:[NSDictionary class]] && [row[@"dry_run"] isEqual:@YES] &&
              [row[@"files"] isEqual:@2] && [row[@"artifacts"] isEqual:@0] && [row[@"skipped_shadows"] isEqual:@0] &&
              [row[@"target_path"] isKindOfClass:[NSString class]],
          "execute --dry-run row: {id, root_path, target_path, dry_run, files, artifacts, skipped_shadows}");
    CHECK(under(e.process.stdoutPath, options.outputDirectory), "execute --dry-run output went to a file");
    mock::killLeftovers();
}

// Amendment 004 (doc 03 v1.3 "Timeouts"): a real tag-apply is TagWrite,
// reported at its budget and never killed, not by cancelReadLane() either;
// tag-apply --dry-run is read-only and killed at its budget. The default
// scenario lists neither command, so the mock answers E_BAD_ARGS: only the
// policy is under test here.
void testTagClasses(intake::ProcessRunner &runner) {
    g_context = "tag-write";
    std::string state = mock::setupState();
    mock::setMode(state, "tag-apply", "slow 0.8");
    intake::CliRunOptions options = testOptions(0.2);
    options.keepOutputFiles = true;
    CliRequest clear = request(CliCommand::TagApply, {"itk_0000000b"});
    clear.tagForm = intake::TagApplyForm::Clear;
    auto run = std::make_shared<CliRun>();
    run->started = intake::startCliCommand(
        runner, mockConfig(state), clear, options, g_callbacks,
        [run](intake::CliBudgetEvent event) {
            run->budgetCalls++;
            if (event == intake::CliBudgetEvent::Timeout) run->timeoutReports++;
            else run->laneReleases++;
        },
        [run](CliResult &&r) {
            run->result = std::move(r);
            run->completions++;
            if (run->result.process.pid > 0) mock::trackGroup(run->result.process.pid, run->result.process.pid);
            dispatch_semaphore_signal(run->done);
        },
        &run->refusal);
    CHECK(run->started, "tag-apply --clear started");
    CHECK(mock::waitUntil([&] { return run->budgetCalls.load() == 1; }, 5.0), "its budget elapsed while it runs");
    CHECK_EQ(runner.cancelReadLane(), 0, "cancelReadLane leaves a tag write alone");
    CHECK(dispatch_semaphore_wait(run->done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0,
          "it completes");
    const CliResult &w = run->result;
    CHECK(mock::lastLine(mock::callsLog(state)) == "tag-apply	itk_0000000b	--clear	--json", "tag-apply argv");
    CHECK(w.commandClass == CommandClass::TagWrite, "TagWrite class");
    CHECK(run->timeoutReports.load() == 1 && run->laneReleases.load() == 0, "E_CLI_TIMEOUT reported at the budget");
    CHECK(w.process.budgetExceeded && !w.process.killedForTimeout && !w.process.hardCapHit && !w.process.cancelled,
          "never signalled, no hard cap");
    CHECK(w.process.end == intake::ProcessEnd::Exited && w.process.elapsedSeconds >= 0.75, "ran to its end");
    CHECK(under(w.process.stdoutPath, options.outputDirectory), "its output went to a file");
    CHECK(w.envelope.outcome == CliOutcome::Failed && hasCode(w, "E_BAD_ARGS"),
          "its real result arrives (here: a CLI without tag-apply)");

    g_context = "tag-dry-run";
    state = mock::setupState();
    mock::setMode(state, "tag-apply", "hang");
    CliRequest preview = request(CliCommand::TagApply, {"itk_0000000b"});
    preview.choicesFile = "/tmp/intake-tests-choices.json";
    preview.dryRun = true;
    preview.offline = true;
    auto dry = runCli(runner, mockConfig(state), preview, testOptions(0.3));
    mock::trackHangPids(state);
    const CliResult &d = dry->result;
    CHECK(d.commandClass == CommandClass::ReadOnly, "tag-apply --dry-run: read-only");
    CHECK(d.process.killedForTimeout && d.process.stdoutPath.empty(), "killed at its budget, through pipes");
    CHECK(d.envelope.outcome == CliOutcome::Timeout && hasCode(d, intake::kErrorCliTimeout), "E_CLI_TIMEOUT");
    mock::killLeftovers();
}

// Setup (doc 03 v1.4, doc 04 "Setup"): bootstrap is its own class, through
// pipes and needing no output directory, killed at its budget and by
// closeReadLane(); init stays Mutating, which still needs one.
void testSetupClasses(intake::ProcessRunner &runner) {
    g_context = "bootstrap-class";
    std::string state = mock::setupState("setup");
    const std::string tree = state + "/root/library";
    const std::string out = state + "/rules";
    CliRequest build = request(CliCommand::Bootstrap);
    build.trees = {tree};
    build.libraryRoots = {tree};
    build.targetRulesDir = out;
    intake::CliRunOptions noDir = testOptions();
    noDir.outputDirectory.clear();
    auto run = runCli(runner, mockConfig(state), build, noDir);
    CHECK(run->started && run->refusal.empty(), "bootstrap needs no output directory");
    const CliResult &b = run->result;
    CHECK(mock::lastLine(mock::callsLog(state)) == "bootstrap\t--tree\t" + tree + "\t--out\t" + out + "\t--json",
          "bootstrap argv");
    CHECK(b.commandClass == CommandClass::Bootstrap, "Bootstrap class");
    CHECK(b.process.stdoutPath.empty() && b.process.stdoutEOF, "through pipes");
    CHECK(b.envelope.outcome == CliOutcome::Ok && mock::fileExists(out + "/genre-map.yaml"), "Ok, maps written");

    g_context = "bootstrap-budget";
    state = mock::setupState("setup");
    mock::setMode(state, "bootstrap", "hang");
    build.trees = {state + "/root/library"};
    build.libraryRoots = build.trees;
    build.targetRulesDir = state + "/rules";
    run = runCli(runner, mockConfig(state), build, testOptions(0.3));
    mock::trackHangPids(state);
    CHECK(run->result.process.killedForTimeout && run->result.envelope.outcome == CliOutcome::Timeout,
          "killed at its budget");
    CHECK(!mock::fileExists(state + "/rules/genre-map.yaml"), "nothing written");
    CHECK(intake::bootstrapLimits().budgetSeconds == 900 && intake::bootstrapLimits().hardCapSeconds == 900 &&
              intake::bootstrapLimits().termGraceSeconds == 10 && intake::bootstrapLimits().killGraceSeconds == 2,
          "bootstrapLimits: 15 minutes, 10 s to SIGKILL, 2 s more");
    mock::killLeftovers();

    g_context = "init-needs-output-directory";
    state = mock::setupState("setup");
    const std::string specDir = mock::newDir("spec");
    const std::string spec = specDir + "/setupspec-" + std::to_string(getpid()) + "-1.json";
    mock::writeFile(spec, "{\"income\":[],\"library\":\"/l\",\"hires_library\":null,\"journal_path\":\"/j\"}");
    CliRequest init = request(CliCommand::Init);
    init.targetRulesDir = state + "/rules";
    init.specFile = spec;
    init.specDirectory = specDir;
    init.dryRun = true;
    auto refused = runCli(runner, mockConfig(state), init, noDir);
    CHECK(!refused->started && refused->refusal == "init needs an output directory",
          "a Mutating class without an output directory is still refused");

    g_context = "close-read-lane";
    // A runner of its own: closeReadLane() closes the read lane for good.
    intake::ProcessRunner own;
    state = mock::setupState("setup");
    mock::setMode(state, "bootstrap", "slow 30");
    mock::setMode(state, "init", "slow 1.5");
    build.trees = {state + "/root/library"};
    build.libraryRoots = build.trees;
    build.targetRulesDir = state + "/rules";
    init.targetRulesDir = state + "/rules";
    auto slowBuild = std::make_shared<CliRun>();
    auto slowInit = std::make_shared<CliRun>();
    for (auto [r, req, opts] : {std::make_tuple(slowBuild, build, testOptions(60)),
                                std::make_tuple(slowInit, init, testOptions(0.3))}) {
        std::shared_ptr<CliRun> target = r;
        target->started = intake::startCliCommand(
            own, mockConfig(state), req, opts, g_callbacks, [target](intake::CliBudgetEvent) { target->budgetCalls++; },
            [target](CliResult &&res) {
                target->result = std::move(res);
                target->completions++;
                if (target->result.process.pid > 0) {
                    mock::trackGroup(target->result.process.pid, target->result.process.pid);
                }
                dispatch_semaphore_signal(target->done);
            },
            &target->refusal);
    }
    CHECK(slowBuild->started && slowInit->started, "both started");
    CHECK(mock::waitUntil([&] { return own.runningCount() == 2; }, 5.0), "both running");
    CHECK(mock::waitUntil([&] { return mock::callsLog(state).find("init\t") != std::string::npos; }, 5.0),
          "init reached the mock");
    CHECK_EQ(own.closeReadLane(), 1, "closeReadLane signals the build only");
    CHECK(dispatch_semaphore_wait(slowBuild->done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC)) == 0,
          "the build ends");
    CHECK(slowBuild->result.process.cancelled && slowBuild->result.envelope.outcome == CliOutcome::Cancelled,
          "cancelled");
    CHECK(!mock::fileExists(state + "/rules/genre-map.yaml"), "a build stopped in its sleep wrote nothing");
    CHECK(dispatch_semaphore_wait(slowInit->done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC)) == 0,
          "the init dry run ends");
    CHECK(slowInit->result.commandClass == CommandClass::Mutating && !slowInit->result.process.cancelled &&
              slowInit->result.envelope.outcome == CliOutcome::Ok && slowInit->budgetCalls.load() == 1,
          "the init dry run (ReportAtBudget) was reported at its budget and ran to its Ok");
    mock::killLeftovers();
}

// income (contract v1.2): read-only, no ids; CLI 0.2.1 does not know it.
void testIncome(intake::ProcessRunner &runner) {
    g_context = "income";
    std::string state = mock::setupState();
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Income), testOptions());
    const CliResult &r = run->result;
    CHECK(mock::lastLine(mock::callsLog(state)) == "income\t--json", "income argv");
    CHECK(r.commandClass == CommandClass::ReadOnly && r.process.stdoutPath.empty(),
          "income: read-only, through pipes");
    NSArray *rows = r.envelope.data;
    bool shaped = r.envelope.outcome == CliOutcome::Ok && [rows isKindOfClass:[NSArray class]] && rows.count == 3;
    CHECK(shaped, "income: Ok, one row per configured folder");
    if (shaped) {
        CHECK([rows[0][@"name"] isEqual:@"dump"] &&
                  [rows[0][@"path"] isEqual:@((state + "/root/income/dump").c_str())] &&
                  [rows[0][@"exists"] isEqual:@YES],
              "income row: {name, path, exists}, absolute path");
        CHECK([rows[1][@"name"] isEqual:@"shop"] && [rows[2][@"name"] isEqual:@"offline"],
              "income rows in file order");
        CHECK([rows[2][@"exists"] isEqual:@NO], "a configured folder that is missing: exists false");
    }

    state = mock::setupState("cli-0.2.1");
    run = runCli(runner, mockConfig(state), request(CliCommand::Income), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed && hasCode(run->result, "E_BAD_ARGS"),
          "CLI 0.2.1: income is an unknown command");
    CHECK(intake::resultScope(CliCommand::Income, run->result.envelope) == ErrorScope::PerCommand,
          "and that failure is per command, never inert");
}

// What `version` from each mock scenario says about command support.
void testFeatureDetection(intake::ProcessRunner &runner) {
    struct Case {
        const char *scenario;
        bool hasCommands, income, reject, resume;
    };
    const Case cases[] = {
        {"default", true, true, true, true},       // CLI 0.3.0: the commands array
        {"cli-0.2.1", false, false, true, true},   // fallback: semver
        {"cli-0.1", false, false, false, false},   // fallback: too old for both
    };
    for (const Case &c : cases) {
        g_context = std::string("feature-detection ") + c.scenario;
        std::string state = mock::setupState(c.scenario);
        auto run = runCli(runner, mockConfig(state), request(CliCommand::Version), testOptions());
        CHECK(run->result.envelope.outcome == CliOutcome::Ok, "version: Ok");
        intake::CliVersionInfo info = intake::parseCliVersionInfo(run->result.envelope.data);
        CHECK(info.hasCommands == c.hasCommands, "commands array presence");
        CHECK(intake::cliSupportsCommand(info, CliCommand::Income) == c.income, "income");
        CHECK(intake::cliSupportsCommand(info, CliCommand::Reject) == c.reject, "reject");
        CHECK(intake::cliSupportsCommand(info, CliCommand::Resume) == c.resume, "per-root resume");
        CHECK(intake::cliSupportsCommand(info, CliCommand::Status), "status");
    }
}

// Doc 03 v1.2 legal source statuses through the runner: E_BAD_STATUS per
// root (exit 1 when others succeed, 2 when none do), against the CLI 0.2.1
// rules (assign from any status, gc skipping a root that is not placed).
void testLegalSourceStatuses(intake::ProcessRunner &runner) {
    g_context = "legal-statuses v1.2";
    std::string state = mock::setupState();
    CliRequest assignPlaced = request(CliCommand::Assign, {"itk_00000012"});
    assignPlaced.collection = "Test Collection B";
    auto run = runCli(runner, mockConfig(state), assignPlaced, testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed && hasCode(run->result, "E_BAD_STATUS") &&
              run->result.envelope.data == nil,
          "assign on a placed root: E_BAD_STATUS, exit 2");
    CHECK(intake::resultScope(CliCommand::Assign, run->result.envelope) == ErrorScope::PerCommand,
          "E_BAD_STATUS is per command");

    run = runCli(runner, mockConfig(state), request(CliCommand::Gc, {"itk_00000012", "itk_0000000d"}),
                 testOptions());
    std::vector<std::string> got = ids(run->result);
    CHECK(run->result.envelope.outcome == CliOutcome::Partial && got.size() == 1 && got[0] == "itk_00000012" &&
              hasCode(run->result, "E_BAD_STATUS"),
          "gc on a placed and a proposed root: partial, the proposed one refused");
    run = runCli(runner, mockConfig(state), request(CliCommand::Gc, {"itk_00000014"}), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Failed && hasCode(run->result, "E_BAD_STATUS"),
          "gc on a rejected root alone: E_BAD_STATUS, exit 2");

    g_context = "legal-statuses 0.2.1";
    state = mock::setupState("cli-0.2.1");
    intake::CliConfig legacy = mockConfig(state);
    legacy.cliVersion = "0.2.1";
    run = runCli(runner, legacy, assignPlaced, testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && ids(run->result).size() == 1,
          "CLI 0.2.1: assign on a placed root is accepted");
    run = runCli(runner, legacy, request(CliCommand::Gc, {"itk_0000000d"}), testOptions());
    NSArray *empty = run->result.envelope.data;
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && [empty isKindOfClass:[NSArray class]] &&
              empty.count == 0,
          "CLI 0.2.1: gc skips a root that is not placed, without an error");
}

// B8: a detached execute through startCliCommand with a caller-named
// stdout file, stderr to /dev/null and a spawn report: the report comes
// before the completion with the paths, and the named file is kept.
void testDetachedNamedOutput(intake::ProcessRunner &runner) {
    g_context = "detached-named";
    std::string state = mock::setupState();
    intake::CliRunOptions options = testOptions();
    options.stdoutFileName = "execute-20261116-101500-123.json";
    options.stderrToDevNull = true;
    auto spawned = std::make_shared<std::atomic<int>>(0);
    auto spawnInfo = std::make_shared<intake::ProcessSpawnInfo>();
    auto completedFirst = std::make_shared<std::atomic<bool>>(false);
    options.onSpawn = [spawned, spawnInfo](const intake::ProcessSpawnInfo &info) {
        *spawnInfo = info;
        (*spawned)++;
    };
    auto run = std::make_shared<CliRun>();
    run->started = intake::startCliCommand(
        runner, mockConfig(state), request(CliCommand::Execute, {"itk_00000010"}), options, g_callbacks, nullptr,
        [run, spawned, completedFirst](CliResult &&r) {
            if (spawned->load() == 0) *completedFirst = true;
            run->result = std::move(r);
            run->completions++;
            dispatch_semaphore_signal(run->done);
        },
        &run->refusal);
    CHECK(run->started && dispatch_semaphore_wait(run->done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0,
          "execute ran");
    const std::string named = options.outputDirectory + "/execute-20261116-101500-123.json";
    CHECK(spawned->load() == 1 && !completedFirst->load(), "one spawn report, before the completion");
    CHECK(spawnInfo->pid == run->result.process.pid && spawnInfo->startTimeKnown && spawnInfo->stdoutPath == named &&
              spawnInfo->stderrPath.empty(),
          "the report: pid, start time, the named stdout, no stderr file");
    CHECK(run->result.commandClass == CommandClass::Detached && run->result.envelope.outcome == CliOutcome::Ok &&
              ids(run->result) == std::vector<std::string>{"itk_00000010"},
          "the result is read from the named file");
    CHECK(run->result.process.stdoutPath == named && mock::fileExists(named) &&
              mock::listDir(options.outputDirectory) == std::vector<std::string>{"execute-20261116-101500-123.json"},
          "the named file is kept; no stderr file, no generated name");
    CHECK(mock::lastLine(mock::callsLog(state)) == "execute\titk_00000010\t--json", "argv: execute <id> --json");

    // The resume argv, for completeness (B8 Resume placement).
    intake::CliRunOptions resumeOptions = testOptions();
    resumeOptions.stdoutFileName = "execute-20261116-101500-124.json";
    resumeOptions.stderrToDevNull = true;
    auto resumed = runCli(runner, mockConfig(state), request(CliCommand::Resume, {"itk_00000011"}), resumeOptions);
    CHECK(resumed->result.envelope.outcome == CliOutcome::Ok &&
              mock::lastLine(mock::callsLog(state)) == "execute\titk_00000011\t--resume\t--json",
          "argv: execute <id> --resume --json");
}

void testResumeNeedsScopedCli(intake::ProcessRunner &runner) {
    g_context = "resume-version";
    std::string state = mock::setupState();
    const std::string logAfterSetup = mock::callsLog(state);
    intake::CliConfig old = mockConfig(state);
    old.cliVersion = "0.2.0";
    auto run = runCli(runner, old, request(CliCommand::Resume, {"itk_00000011"}), testOptions());
    CHECK(!run->started && run->refusal.find("every placing root") != std::string::npos,
          "resume on CLI 0.2.0 is refused: it would resume every placing root");
    CHECK_EQ(completionsAfterFlush({run}), 0, "no handler ran");
    CHECK(mock::callsLog(state) == logAfterSetup, "nothing reached the mock");
}

void testZeroIdsRefused(intake::ProcessRunner &runner) {
    g_context = "zero-ids";
    std::string state = mock::setupState();
    const std::string logAfterSetup = mock::callsLog(state);
    CHECK(logAfterSetup == "--mock-setup\tdefault\n", "calls.log holds only the setup line");

    const CliCommand mutating[] = {CliCommand::Propose, CliCommand::Assign, CliCommand::Approve,
                                   CliCommand::Reject, CliCommand::Execute, CliCommand::Resume};
    std::vector<std::shared_ptr<CliRun>> runs;
    int refused = 0, total = 0;
    for (CliCommand cmd : mutating) {
        for (bool dry : {false, true}) {
            CliRequest r = request(cmd);
            r.dryRun = dry;
            if (cmd == CliCommand::Assign) r.collection = "Test Collection A";
            auto run = runCli(runner, mockConfig(state), r, testOptions());
            total++;
            if (!run->started && !run->refusal.empty()) refused++;
            runs.push_back(run);
        }
    }
    CHECK_EQ(refused, total, "every mutating command with no ids is refused");
    CHECK_EQ(completionsAfterFlush(runs), 0, "no handler ran for a refused call");
    CHECK(mock::callsLog(state) == logAfterSetup, "nothing reached the mock");

    // Invalid ids could select more than meant, or turn into flags.
    const char *badIds[] = {"--approved", "--all", "--all-resolved", "itk_0000000G", "itk_0000000b ",
                            "ITK_0000000B", "", "/tmp", "income/dump"};
    int badRefused = 0;
    runs.clear();
    for (const char *bad : badIds) {
        auto run = runCli(runner, mockConfig(state), request(CliCommand::Execute, {"itk_00000010", bad}),
                          testOptions());
        if (!run->started) badRefused++;
        runs.push_back(run);
    }
    CHECK_EQ(badRefused, (int)(sizeof badIds / sizeof badIds[0]), "every invalid id is refused");
    CHECK_EQ(completionsAfterFlush(runs), 0, "no handler ran for an invalid id");
    CHECK(mock::callsLog(state) == logAfterSetup, "still nothing reached the mock");
}

void testZeroIdsGcRefused(intake::ProcessRunner &runner) {
    g_context = "zero-ids-gc";
    std::string state = mock::setupState();
    const std::string logAfterSetup = mock::callsLog(state);
    auto run = runCli(runner, mockConfig(state), request(CliCommand::Gc), testOptions());
    CHECK(!run->started, "bare gc is refused");
    CHECK(run->refusal.find("no ids") != std::string::npos, "the refusal says why");
    CliRequest dry = request(CliCommand::Gc);
    dry.dryRun = true;
    auto dryRun = runCli(runner, mockConfig(state), dry, testOptions());
    CHECK(!dryRun->started, "bare gc --dry-run is refused too");
    CHECK_EQ(completionsAfterFlush({run, dryRun}), 0, "no handler ran");
    CHECK(mock::callsLog(state) == logAfterSetup, "gc never reached the mock");
}

void testNoCliConfigurations(intake::ProcessRunner &runner) {
    g_context = "no-cli";
    std::string state = mock::setupState();
    const std::string logAfterSetup = mock::callsLog(state);

    intake::CliConfig empty = mockConfig(state);
    empty.cliPath.clear();
    auto run = runCli(runner, empty, request(CliCommand::Status), testOptions());
    CHECK(run->started && run->result.envelope.outcome == CliOutcome::NoCli && hasCode(run->result, "E_NO_CLI"),
          "no CLI path: E_NO_CLI through the completion");
    CHECK(run->result.process.pid == 0, "no CLI path: nothing spawned");

    intake::CliConfig missing = mockConfig(state);
    missing.cliPath = "/nonexistent/intake";
    run = runCli(runner, missing, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::NoCli, "missing binary: E_NO_CLI");
    CHECK(intake::resultScope(CliCommand::Status, run->result.envelope) == ErrorScope::ProviderInert,
          "missing binary on status: provider inert");

    intake::CliConfig ts = mockConfig(state);
    ts.cliPath = mock::newDir("cli") + "/cli.ts";
    mock::writeFile(ts.cliPath, "// not run\n");
    run = runCli(runner, ts, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::NoCli &&
              run->result.envelope.detail.find("bun") != std::string::npos,
          ".ts without bun: E_NO_CLI naming bun");

    intake::CliConfig noState = mockConfig("");
    run = runCli(runner, noState, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::NoCli &&
              run->result.envelope.detail == "exit code 64",
          "a CLI that refuses to run (exit 64): E_NO_CLI");

    intake::CliRunOptions noOut = testOptions();
    noOut.outputDirectory.clear();
    run = runCli(runner, mockConfig(state), request(CliCommand::Approve, {"itk_0000000d"}), noOut);
    CHECK(!run->started, "a mutating call without an output directory is refused");
    CHECK_EQ(completionsAfterFlush({run}), 0, "no handler ran for it");
    CliRequest dryNoOut = request(CliCommand::Gc, {"itk_00000012"});
    dryNoOut.dryRun = true;
    run = runCli(runner, mockConfig(state), dryNoOut, noOut);
    CHECK(!run->started, "a dry run without an output directory is refused");
    CHECK_EQ(completionsAfterFlush({run}), 0, "no handler ran for it either");
    CHECK(mock::callsLog(state) == logAfterSetup, "none of these reached the mock");
}

// The bundled CLI: called like any other, with its own text when macOS
// stopped it. A quarantined file without an execute bit stands for a
// refused one (both fail to spawn with EACCES).
void testBundledCli(intake::ProcessRunner &runner) {
    g_context = "bundled";
    std::string state = mock::setupState();
    intake::CliConfig bundled = mockConfig(state);
    bundled.cliSource = intake::CliSource::Bundled;
    auto run = runCli(runner, bundled, request(CliCommand::Status), testOptions());
    CHECK(run->started && run->result.envelope.outcome == CliOutcome::Ok, "it runs");

    const std::string blocked = mock::newDir("cli") + "/intake";
    mock::writeFile(blocked, "not run\n");
    const char *value = "0081;00000000;Test;";
    CHECK(setxattr(blocked.c_str(), "com.apple.quarantine", value, strlen(value), 0, 0) == 0, "quarantined");
    intake::CliConfig config = mockConfig(state);
    config.cliPath = blocked;
    run = runCli(runner, config, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::NoCli &&
              run->result.envelope.detail.find("macOS") == std::string::npos,
          "the user's own CLI keeps the ordinary text");
    config.cliSource = intake::CliSource::Bundled;
    run = runCli(runner, config, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::NoCli && hasCode(run->result, "E_NO_CLI") &&
              run->result.envelope.detail.find("Privacy & Security") != std::string::npos,
          "the bundled one says what to do");
    CHECK(intake::resultScope(CliCommand::Status, run->result.envelope) == ErrorScope::ProviderInert,
          "on status: provider inert");
}

void testTsThroughBun(intake::ProcessRunner &runner) {
    g_context = "bun";
    std::string state = mock::setupState();
    std::string dir = mock::newDir("bun");
    std::string cli = dir + "/cli.ts";
    mock::writeFile(cli, "// stands in for tools/intake/src/cli.ts\n");
    // A stand-in bun: records what it was asked to run, then runs the mock.
    mock::writeFile(dir + "/bun",
                    "#!/bin/bash\n"
                    "printf '%s\\n' \"$1\" > '" + dir + "/arg1'\n"
                    "printf '%s\\n' \"$PATH\" > '" + dir + "/path'\n"
                    "shift\n"
                    "exec '" + mock::mockPath() + "' \"$@\"\n",
                    0755);
    intake::CliConfig config = mockConfig(state);
    config.cliPath = cli;
    config.bunSearchDirs = {g_noBunDir, dir};
    auto run = runCli(runner, config, request(CliCommand::Status), testOptions());
    CHECK(run->result.envelope.outcome == CliOutcome::Ok && ids(run->result).size() == 16,
          ".ts CLI ran through bun");
    CHECK(mock::readFile(dir + "/arg1") == cli + "\n", "bun got the .ts path as its first argument");
    CHECK(mock::readFile(dir + "/path").rfind(dir + ":/opt/homebrew/bin:/usr/local/bin:", 0) == 0,
          "PATH starts with the bun directory, then the standard directories");
}

} // anonymous namespace

int main(void) {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        g_callbacks = dispatch_queue_create("intake.tests.callbacks", DISPATCH_QUEUE_SERIAL);
        g_noBunDir = mock::newDir("nobun");
        intake::ProcessRunner runner;

        testVersionAndStatus(runner);
        testStatusModes(runner);
        testInventoryScopes(runner);
        testMutatingCalls(runner);
        testSlowMutatingReportsThenCompletes(runner);
        testClassPolicies(runner);
        testDryRunsNotKilledAtBudget(runner);
        testIncome(runner);
        testTagClasses(runner);
        testSetupClasses(runner);
        testFeatureDetection(runner);
        testLegalSourceStatuses(runner);
        testResumeNeedsScopedCli(runner);
        testDetachedNamedOutput(runner);
        testZeroIdsRefused(runner);
        testZeroIdsGcRefused(runner);
        testNoCliConfigurations(runner);
        testBundledCli(runner);
        testTsThroughBun(runner);

        g_context = "defaults";
        std::string out = intake::defaultCliOutputDirectory();
        const std::string suffix = "/Library/Caches/foo_jl_intake";
        CHECK(out.size() > suffix.size() && out.compare(out.size() - suffix.size(), suffix.size(), suffix) == 0,
              "production output directory: ~/Library/Caches/foo_jl_intake (computed, not created)");

        g_context = "teardown";
        CHECK_EQ(runner.runningCount(), 0, "no process left running");
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
