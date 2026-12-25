//
//  IntakeCliRunner.h
//  foo_jl_intake
//
//  One intake CLI call end to end: IntakeCommandArgs builds it,
//  a ProcessService runs it under the policy of its command class, and
//  IntakeEnvelope interprets what it left behind (PLAN.md B1, 3.4).
//
//   Class          Output                   Budget
//   ReadOnly       pipes                    KillAtBudget (E_CLI_TIMEOUT, killed)
//   Mutating       files in outputDirectory ReportAtBudget (E_CLI_TIMEOUT
//                                           reported through onBudget, the
//                                           real result follows; killed only
//                                           at the hard cap). Dry runs too:
//                                           doc 03 v1.2 classifies a command
//                                           whatever its flags.
//   ExecuteDryRun  files in outputDirectory ReportOnly (no E_CLI_TIMEOUT:
//                                           doc 03 excepts `execute`, dry run
//                                           included; the budget is only the
//                                           mutation lane's release, the real
//                                           result follows; never killed)
//   Detached       files in outputDirectory Unbounded (no report, never
//                                           killed)
//   TagWrite       files in outputDirectory ReportOnly (E_CLI_TIMEOUT
//                                           reported through onBudget, the
//                                           real result follows; never
//                                           killed, no hard cap: doc 03 v1.3
//                                           "Never killed by a consumer")
//   Bootstrap      pipes                    KillAtBudget, with the caller's
//                                           bootstrapLimits() (15 minutes;
//                                           doc 03 v1.4: the consumer kills
//                                           bootstrap at 15 minutes and at
//                                           quit). Its output is small.
//
//  ReadOnly covers `tags` and `tag-apply --dry-run` too (doc 03 v1.3); the
//  caller gives them a 5-minute budget in CliRunOptions::limits
//  (IntakeTagAddress tagReadLimits).
//
//  ProcessService::cancelReadLane() and closeReadLane() (on_quit) kill
//  ReadOnly and Bootstrap calls (both KillAtBudget) and leave every other
//  class running.
//
//  Only the classes whose output goes to files need an output directory:
//  a request of one of them without it is refused. ReadOnly and Bootstrap
//  use pipes and need none.
//
//  A refused request (IntakeCommandArgs: a mutating command with no ids, an
//  invalid id, ...) returns false synchronously: nothing is spawned and no
//  handler runs. Everything else returns true and the completion runs
//  exactly once on `callbacks`, including the host-synthesized E_NO_CLI for a
//  configuration that cannot run (no CLI path, bun missing).
//
//  Thread-safety: may be called from any thread; see IntakeProcessTypes.h.
//

#pragma once

#include <functional>
#include <memory>
#include <string>

#include "intake/IntakeCliChoice.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeProcessTypes.h"

JL_COMPONENT_BEGIN(intake)

// What a call asks the system it runs on.
struct CliHost {
    CliFiles files;
    // Why the bundled CLI at `path` did not get going (bundledFailureText).
    std::function<BundledFailure(const ProcessResult &result, const std::string &path)> bundledFailure;
    // For handlers without a lane of their own: they run on its main thread.
    std::shared_ptr<Executor> executor;
    path::Style style = path::kNative;
};

struct CliRunOptions {
    ProcessLimits limits;        // budgets and caps; the defaults are production's
    std::string outputDirectory; // required for every class but ReadOnly and Bootstrap
    bool keepOutputFiles = false;
    // Every class but ReadOnly (B8, detached execute runs): a caller-named
    // stdout file in outputDirectory and stderr to /dev/null
    // (ProcessSpec::stdoutFileName, stderrToDevNull): the runner never
    // unlinks or sweeps a caller-named file.
    std::string stdoutFileName;
    bool stderrToDevNull = false;
    // Optional: runs once on `callbacks` when the child has been spawned, before
    // its completion, with the pid, start time and output paths (never for a
    // refused request, a NoCli configuration or a failed spawn).
    ProcessSpawnHandler onSpawn;
};

struct CliResult {
    CliCommand command = CliCommand::Version;
    CommandClass commandClass = CommandClass::ReadOnly;
    EnvelopeResult envelope;
    ProcessResult process;       // diagnostics: stderr, elapsed, pid, flags
};

// What the elapsed budget means for the call (doc 03 v1.2 "Timeouts", doc 04
// "Timeouts" table: classified by command, whatever its flags).
enum class CliBudgetEvent {
    // ReadOnly (being killed; its completion follows with outcome Timeout),
    // Mutating, dry runs included, or TagWrite (both keep running): report
    // E_CLI_TIMEOUT.
    Timeout,
    // ExecuteDryRun: `execute` is excepted from the report, so no
    // E_CLI_TIMEOUT. The call keeps running and is never killed; the
    // mutation lane may let go of it (doc 04 "Mutation lane").
    LaneRelease,
};

// The event for a class: Timeout, except LaneRelease for ExecuteDryRun.
// Detached calls have no budget and never get one.
CliBudgetEvent budgetEventFor(CommandClass commandClass);

// The limits of a `bootstrap` call (doc 03 v1.4 "Timeouts", "Killing a
// command"): killed at 15 minutes, SIGTERM first and SIGKILL 10 s later,
// Abandoned 2 s after that. The hard cap equals the budget.
ProcessLimits bootstrapLimits();

// The class writes its output to files in CliRunOptions::outputDirectory.
bool commandClassUsesFiles(CommandClass commandClass);

// Runs on `callbacks` once, when the budget elapses (never for Detached).
using CliBudgetHandler = std::function<void(CliBudgetEvent event)>;
using CliCompletion = std::function<void(CliResult &&result)>;

// False, with `refusal` (optional) set, when the request is refused. The
// refusal and the budget report are logged at Debug only: every caller
// logs its own outcome line, with its context. The handlers run on
// `callbacks`, null for the main thread; that takes `host.executor`.
bool startCliCommand(ProcessService &processes, const CliHost &host, const CliConfig &config,
                     const CliRequest &request, const CliRunOptions &options, std::shared_ptr<Lane> callbacks,
                     CliBudgetHandler onBudget, CliCompletion completion, std::string *refusal);

// One Debug line for a finished call (PLAN.md 3.10): the command, its
// outcome, exit code or signal (or why it did not run), duration and error
// codes; never its output. Every caller logs it for every call.
void logCliResult(const CliResult &result);

JL_COMPONENT_END
