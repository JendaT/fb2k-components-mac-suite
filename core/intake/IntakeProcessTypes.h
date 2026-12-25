//
//  IntakeProcessTypes.h
//  foo_jl_intake
//
//  A child process as its callers see it: what to run and under which
//  budget, what is reported, and the service that runs it. ProcessRunner
//  (IntakeProcess) implements the service; the rules are at the top of
//  IntakeProcess.h.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Executor.h"

JL_COMPONENT_BEGIN(intake)

enum class OutputTarget {
    Pipes,
    Files,
};

enum class BudgetPolicy {
    KillAtBudget,   // read-only: report, SIGTERM the group, SIGKILL after the grace
    ReportAtBudget, // mutating: report, keep running; terminate at the hard cap
    ReportOnly,     // execute dry runs, tag writes: budget handler, keep running; never signalled
    Unbounded,      // execute and resume: no report, never signalled by the runner
};

struct ProcessLimits {
    double budgetSeconds = 10.0;          // doc 03: the component uses 10 s
    double termGraceSeconds = 10.0;       // SIGTERM -> SIGKILL (doc 03 v1.3: no sooner than 10 s)
    double killGraceSeconds = 2.0;        // SIGKILL -> Abandoned
    double hardCapSeconds = 15.0 * 60.0;  // ReportAtBudget only, measured from the start
    double drainGraceSeconds = 1.0;       // after exit, the longest wait for pipe EOF
    size_t stdoutCap = size_t(32) << 20;  // 32 MB
    size_t stderrCap = size_t(64) << 10;  // 64 KB
};

struct ProcessSpec {
    std::string executable;                // run directly: no PATH search, no shell
    std::vector<std::string> arguments;    // the full argv, argv[0] included
    std::vector<std::string> environment;  // the full environment, "NAME=value" each
    OutputTarget output = OutputTarget::Pipes;
    std::string outputDirectory;           // Files only: absolute, created (0700) when missing
    bool keepOutputFiles = false;          // Files only: leave the files (diagnostics, tests)
    // Files only: a plain file name in outputDirectory (no '/', not "." or
    // "..") for stdout instead of the generated name; created new, never
    // unlinked or swept by the runner (see the top of this file).
    std::string stdoutFileName;
    std::string stderrFileName;            // the same for stderr; ignored with stderrToDevNull
    bool stderrToDevNull = false;          // Files only: stderr to /dev/null, no stderr file
    BudgetPolicy policy = BudgetPolicy::KillAtBudget;
    ProcessLimits limits;
};

// When a process started, as the system tells it. With the pid it names one process for good: a reused
// pid has another start time.
struct ProcessStartTime {
    uint64_t seconds = 0;
    uint32_t micros = 0;
    bool operator==(const ProcessStartTime &other) const {
        return seconds == other.seconds && micros == other.micros;
    }
    bool operator!=(const ProcessStartTime &other) const { return !(*this == other); }
};

// What start() reports once the child exists (see the top of this file).
struct ProcessSpawnInfo {
    uint64_t token = 0;
    std::int64_t pid = 0;         // also the process group id
    bool startTimeKnown = false;  // false when the child had already exited
    ProcessStartTime startTime;
    std::string stdoutPath;       // Files: where stdout goes
    std::string stderrPath;       // Files: where stderr goes; empty for /dev/null
};

enum class ProcessEnd {
    Exited,      // exitCode is valid
    Signaled,    // termSignal is valid (our own kill included)
    SpawnFailed, // nothing ran; spawnErrno and spawnStage say why
    Abandoned,   // signalled, still alive after SIGKILL + grace; reaped later
    WaitFailed,  // waitpid could not return the status (another party reaped it)
};

struct ProcessResult {
    ProcessEnd end = ProcessEnd::SpawnFailed;
    int exitCode = -1;
    int termSignal = 0;
    int spawnErrno = 0;
    std::string spawnErrorText;   // the system's words for spawnErrno
    std::string spawnStage;       // SpawnFailed: "output directory", "pipe", "spawn", ...
    std::int64_t pid = 0;         // also the process group id; 0 when nothing ran

    bool budgetExceeded = false;  // still running when the budget elapsed
    bool killedForTimeout = false;// signalled by the runner for the budget or the hard cap
    bool hardCapHit = false;      // ReportAtBudget reached hardCapSeconds
    bool cancelled = false;       // signalled by cancelReadLane()

    std::string stdoutData;
    std::string stderrData;
    bool stdoutTruncated = false; // more than stdoutCap bytes were written
    bool stderrTruncated = false;
    bool stdoutEOF = false;       // Pipes: false when the drain grace ended the wait
    std::string outputError;      // Files: why the output could not be read back

    std::string stdoutPath;       // Files with keepOutputFiles, or caller-named: where the output is
    std::string stderrPath;       // the same; empty for /dev/null
    double elapsedSeconds = 0;
};

// Runs once on the caller's lane when the child has been spawned, before
// its budget report and completion (on a serial lane).
using ProcessSpawnHandler = std::function<void(const ProcessSpawnInfo &info)>;
// Runs on the caller's lane when the budget elapses (not for Unbounded).
// On a serial lane it always runs before the completion.
using ProcessBudgetHandler = std::function<void(std::int64_t pid)>;
// Runs exactly once on the caller's lane.
using ProcessCompletion = std::function<void(ProcessResult &&result)>;

// What starts a process. IntakeProcess.h documents each rule named here.
class ProcessService {
public:
    virtual ~ProcessService() = default;

    // Starts `spec` asynchronously and returns a token (never 0) for logs.
    // Spawn failures arrive through `onComplete` like any other result. The
    // handlers run on `callbacks`, null for the main thread; `onSpawn` and
    // `onBudget` may be empty.
    virtual uint64_t start(ProcessSpec spec, std::shared_ptr<Lane> callbacks, ProcessSpawnHandler onSpawn,
                           ProcessBudgetHandler onBudget, ProcessCompletion onComplete) = 0;

    // Synchronously marks every KillAtBudget process that has not exited
    // cancelled and kills it as every kill goes (SIGTERM now, SIGKILL
    // termGraceSeconds later, Abandoned killGraceSeconds after that; one
    // whose budget kill already started keeps its timers). Its completion
    // follows as usual. ReportAtBudget, ReportOnly and Unbounded processes
    // are left running (on_quit, PLAN.md 3.2). Returns how many processes it
    // marked.
    virtual size_t cancelReadLane() = 0;

    // cancelReadLane(), and the read lane stays closed: a KillAtBudget
    // process whose spawn runs after this call (a start() racing it
    // included) is never spawned; it completes with cancelled set and
    // end == SpawnFailed (stage "read lane closed", ECANCELED). Other
    // policies still start. For on_quit: only the SIGTERM is certain there
    // (the process may end before the SIGKILL is due), which doc 03 allows.
    // Returns like cancelReadLane().
    virtual size_t closeReadLane() = 0;

    // Synchronously: processes started and not yet reaped, abandoned ones
    // included. For diagnostics and tests.
    virtual size_t runningCount() const = 0;
};

JL_COMPONENT_END
