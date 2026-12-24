//
//  IntakeProcess.h
//  foo_jl_intake
//
//  Runs one child process at a time per call, with no way to hang, deadlock,
//  leak descriptors or leave zombies (PLAN.md B1, risks 1 and 2). Generic:
//  knows nothing about the intake CLI; IntakeCliRunner composes it with
//  IntakeCommandArgs and IntakeEnvelope.
//
//  How a process is started:
//   - posix_spawn, never a shell and never NSTask (no process-group kill).
//   - POSIX_SPAWN_SETPGROUP: the child leads its own process group, so the
//     whole tree (bun, its helpers, a sleeping grandchild) is signalled with
//     one kill(-pgid).
//   - POSIX_SPAWN_CLOEXEC_DEFAULT plus explicit file actions for 0 to 2: the
//     child inherits nothing else, so a child that outlives foobar2000 never
//     holds its sockets or database files. stdin is /dev/null.
//   - The signal mask is emptied and every signal reset to its default:
//     a child spawned from a GCD thread would otherwise start with that
//     thread's blocked signals, SIGTERM included, and an inherited SIG_IGN
//     for SIGPIPE would survive exec.
//
//  Output targets:
//   - Pipes (read-lane calls): both pipes are drained by GCD read sources on
//     the runner's queue, concurrently, so a full pipe never blocks the
//     child. Caps: stdout 32 MB, stderr 64 KB by default; bytes past a cap
//     are read and dropped, and the result says so.
//   - Files (mutation-lane and execute calls): stdout and stderr go to two
//     new files in the caller's output directory (production uses
//     ~/Library/Caches/foo_jl_intake/), read with the same caps after exit
//     and then deleted. A command that outlives foobar2000 keeps writing to
//     its files and never hits SIGPIPE halfway through a non-atomic sidecar
//     write (PLAN.md 3.4). The files are named
//     intake-<pid>-<seq>-<ms>.out/.err, unique within the process. The
//     first Files call of a runner into a directory deletes the output files
//     there whose creating process no longer exists (a call that outlived
//     an earlier foobar2000 is never reaped, so nothing else would).
//   - Caller-named files (B8, detached execute runs): stdoutFileName and
//     stderrFileName replace the generated names, and stderrToDevNull sends
//     stderr to /dev/null with no file at all. A caller-named file is
//     created new (O_EXCL), read back at exit like any output, and never
//     unlinked or swept by the runner: the caller owns it. The sweep above
//     only matches the generated intake-<pid>-... names, so it can never
//     delete the output of a detached run that outlives its foobar2000 (a
//     detached call with generated names would lose them to the next
//     session's sweep while its child still writes: name them).
//
//  Spawn report (B8): start() can take a spawn handler, which runs on the
//  caller's queue as soon as the child exists, before its budget report
//  and its completion (on a serial callback queue), with the pid, the
//  child's start time (proc_pidinfo, read before the child can be reaped,
//  so the pid cannot have been reused) and the output paths. A spawn that
//  fails never calls it.
//
//  Completion: the process has exited and both pipes reached EOF, or at most
//  `drainGraceSeconds` after exit when an orphaned grandchild still holds a
//  pipe. The exit is seen by a DISPATCH_SOURCE_TYPE_PROC source and reaped
//  with waitpid, so no zombie remains. The completion handler runs exactly
//  once, on the caller's queue.
//
//  Every kill (doc 03 v1.3 "Killing a command", amendment 004.14): SIGTERM
//  to the group, SIGKILL `termGraceSeconds` (10 s) later if the leader has
//  not exited, and Abandoned (below) `killGraceSeconds` (2 s) after the
//  SIGKILL. The budget path, the hard cap and cancelReadLane() /
//  closeReadLane() all use it. The CLI stops a helper run on SIGTERM (it
//  kills the helper's group and waits up to 5 s for it), so a kill never
//  cuts a tag helper or an unpack short without that chance.
//
//  Budgets (PLAN.md 3.4):
//   - KillAtBudget (read-only calls): at the budget the budget handler runs,
//     and the group is killed as above. The result has killedForTimeout
//     set. On completion any member of the group still alive is SIGKILLed
//     while the leader is unreaped, so its group id cannot have been
//     reused.
//   - ReportAtBudget (mutating calls): at the budget the budget handler runs
//     and the process keeps running; the completion delivers its real
//     result. At `hardCapSeconds` from the start it is killed like a
//     read-only call (SIGTERM, then SIGKILL, and on completion the rest of
//     the group is SIGKILLed).
//   - ReportOnly (execute and resume dry runs, a real tag-apply): at the
//     budget the budget handler runs and the process keeps running, like
//     ReportAtBudget, but there is no hard cap: never signalled by the
//     runner, not even by cancelReadLane(). IntakeCliRunner turns that
//     budget into a lane release for an execute dry run (doc 03 excepts
//     execute) and into an E_CLI_TIMEOUT report for a tag write.
//   - Unbounded (execute, resume): no budget, never signalled by the runner,
//     not even by cancelReadLane().
//  A budget or hard-cap timer that fires while the leader's exit is still
//  queued sees the zombie (waitid WNOWAIT) and treats the process as exited,
//  so a call that ended right at its budget keeps its real result.
//  If a signalled process is still alive `killGraceSeconds` after its SIGKILL
//  (uninterruptible sleep on a dead network share), the completion is
//  delivered anyway with end == Abandoned; the runner keeps watching the pid
//  and reaps it whenever it exits.
//
//  Thread-safety: every method may be called from any thread. All process
//  state lives on one private serial queue. Do not call the synchronous
//  methods (cancelReadLane, closeReadLane, runningCount) from inside a
//  budget or completion handler that runs on a queue those methods could be
//  waiting behind; the runner's own queue is private, so ordinary caller
//  queues are fine.
//
//  Lifetime: the runner's state stays alive while any of its processes is
//  running, even if the ProcessRunner object is destroyed first; destroying
//  it never signals anything, and such a process is still reaped (and its
//  completion delivered) when it exits.
//

#pragma once

#include <dispatch/dispatch.h>
#include <sys/types.h>

#include <memory>

#include "IntakeNames.h"
#include "intake/IntakeProcessTypes.h"

namespace intake JL_HIDDEN {

// The start time of `pid`. False for a pid that does not exist, a zombie
// (exited and not yet reaped: the kernel no longer reports it), or a process
// this user may not inspect (EPERM: another user's).
bool readProcessStartTime(pid_t pid, ProcessStartTime &out);

// Sends `signal` to process group `pgid`; returns like kill(2). Tests
// replace it to simulate a process that ignores every signal.
using ProcessSignalSender = int (*)(pid_t pgid, int signal);

class ProcessRunner final : public ProcessService {
public:
    // `signalSender` nullptr means kill(-pgid, signal).
    explicit ProcessRunner(ProcessSignalSender signalSender = nullptr);
    ~ProcessRunner() override;
    ProcessRunner(const ProcessRunner &) = delete;
    ProcessRunner &operator=(const ProcessRunner &) = delete;

    // Starts `spec` asynchronously and returns a token (never 0) for logs.
    // Spawn failures arrive through `onComplete` like any other result.
    // `callbackQueue` nil means the main queue. `onBudget` may be empty.
    uint64_t start(ProcessSpec spec, dispatch_queue_t callbackQueue,
                   ProcessBudgetHandler onBudget, ProcessCompletion onComplete);
    // The same, with a spawn report (`onSpawn` may be empty).
    uint64_t start(ProcessSpec spec, dispatch_queue_t callbackQueue, ProcessSpawnHandler onSpawn,
                   ProcessBudgetHandler onBudget, ProcessCompletion onComplete);

    // ProcessService: the same on a lane, null for the main queue.
    uint64_t start(ProcessSpec spec, std::shared_ptr<jl::Lane> callbacks, ProcessSpawnHandler onSpawn,
                   ProcessBudgetHandler onBudget, ProcessCompletion onComplete) override;

    size_t cancelReadLane() override;
    size_t closeReadLane() override;
    size_t runningCount() const override;

    struct Impl;

private:
    std::shared_ptr<Impl> impl_;
};

} // namespace intake
