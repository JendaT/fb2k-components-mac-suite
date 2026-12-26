//
//  IntakeExecuteTracker.h
//  foo_jl_intake
//
//  Detached execute and resume runs (PLAN.md B8, 3.7; doc 04 v1.2 "Context
//  actions" Execute and Resume bullets, "CLI invocation"). SDK-free:
//  Integration (IntakeActions) spawns the runs, keeps the tracker on the
//  main thread and does the file work on its mutation queue.
//
//  Files, all in the output directory (production:
//  ~/Library/Caches/foo_jl_intake/), sharing one stem
//  "execute-<token>" (token: 1 to 64 of [A-Za-z0-9-]; newRunStem makes
//  "execute-YYYYMMDD-HHMMSS-mmm" in local time, uniqueRunStem adds "-2"...
//  when a file of that stem exists):
//   - <stem>.json: the run's stdout, written by the CLI (the runner's
//     caller-named output: never unlinked or swept by it). stderr goes to
//     /dev/null.
//   - <stem>.run: the run file (IntakeRunFile.h), written atomically (to
//     <stem>.tmp, fsync, rename). A provisional one is written before the
//     spawn, so a run whose foobar2000 is gone before the pid is known (a
//     crash, a quit, a failed rewrite) is never an orphan output; once the
//     child exists the full run file replaces it.
//  A real `tag-apply` runs under a second stem, "tagwrite-<token>". Older
//  builds know only execute- names and leave tagwrite- files alone, so a
//  downgrade never sweeps a running write. scanLeftoverRuns treats both
//  stems alike; the caller hands tag-apply runs to the tag flow (they never
//  enter ExecuteTracker).
//  Nothing else in the directory is ever touched: the runner's
//  intake-<pid>-... files, names of other forms, and anything that is not a
//  regular file (directories, symlinks) are left alone.
//
//  Liveness (PLAN.md 3.7 step 6): a run is live when its pid exists AND its
//  start time equals the run file's (LivenessCheck; the Mac's is
//  processIsLive, IntakeRunProcesses.h). Image names are never used: the CLI
//  may be bun, a wrapper script or a compiled binary. A reused pid has
//  another start time; an ended process, a missing pid or one this user may
//  not inspect is not live.
//
//  Leftovers at init (scanLeftoverRuns, once per session, before this
//  process starts any run in the directory), per stem:
//   - a run file that parses, live: Adopt (Integration holds the lane,
//     marks the roots running and watches the pid);
//   - a run file that parses, dead: Finish (its output is read here; the
//     caller applies it, then deleteRunFiles);
//   - a provisional run file: its liveness is whether a process of this
//     user still has the output open (OutputWriterLookup). One does: Adopt,
//     with that process's pid and start time in the file;
//     None: Finish when the output exists; with no output the CLI never
//     started (the runner creates the output before the spawn): Sweep;
//   - a run file that does not parse, or names another output: Sweep (the
//     run file, its output and its temp file are deleted);
//   - an output or temp file with no run file: Sweep.
//  A stale <stem>.tmp next to a good run file is deleted too.
//
//  A detached run's output has no exit code when the run was not our child
//  (adopted, or finished by a later session): parseDetachedOutput infers it
//  from the envelope (ok true: 0; ok false with data null or an empty array:
//  2, as parseEnvelope accepts both for exit 2; else 1) and
//  then applies the usual envelope rules (IntakeEnvelope), so a truncated
//  or empty output is E_NO_CLI.
//
//  Result (summarizeRun): summarizeMutation, except that a resume row with
//  resumed "reverted_to_approved" (commands-p3.ts resumeRoot) is a per-root
//  failure, not a success: the root ended `approved` (doc 04 v1.2).
//
//  Tracker states (ExecuteTracker, main thread):
//    Starting  own run: lane taken, spawn requested, no pid yet
//    Running   own run: the child is running (the runner reaps it)
//    Adopted   a run of an earlier session, still running
//    Exited    its process has ended; the result is being read
//  begin -> Starting -> spawned -> Running -> exited -> Exited -> remove;
//  adopt -> Adopted -> exited -> Exited -> remove; remove from any state.
//  Every tracked run's roots count as roots in a live run (Resume stays
//  disabled on them).
//
//  Thread-safety: the tracker is not thread-safe (main thread only). The
//  file functions and parsers are reentrant.
//

#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "common/DateTime.h"
#include "common/Path.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeMutationResult.h"
#include "intake/IntakeRunFile.h"
#include "intake/IntakeTagWriteRun.h"  // RunFileStore

JL_COMPONENT_BEGIN(intake)

// --- the files ---

// What this module needs of the disk. Paths are those it was given, joined
// with a file's name. Stateless: any thread may use it.
class RunFileAccess {
public:
    virtual ~RunFileAccess() = default;
    // The names in `dir`. A missing folder has none and is no error; false,
    // with the reason, when it can't be listed.
    virtual bool list(const std::string &dir, std::vector<std::string> &names, std::string &error) = 0;
    // Something has this name, a link that leads nowhere too.
    virtual bool exists(const std::string &path) = 0;
    // A file: no folder and no link.
    virtual bool isFile(const std::string &path) = 0;
    // A file (no link) of at most `cap` bytes. False, with the reason and
    // `text` empty, when it can't be read whole.
    virtual bool read(const std::string &path, size_t cap, std::string &text, std::string &error) = 0;
    // Writes `path` for this user alone through `temp`, both in `dir`: on the
    // disk before the rename, so readers see the old file or the new one,
    // whole. Creates `dir` when it is missing and replaces a file left at
    // `temp`; writes through no link. False, with the reason, when it can't;
    // then no `temp` is left.
    virtual bool replace(const std::string &dir, const std::string &path, const std::string &temp, const std::string &text,
                         std::string &error) = 0;
    // Deletes a file (no folder, no link). True when it is gone by this call.
    virtual bool remove(const std::string &path) = 0;
};

// newRunStem (IntakeRunFile.h), with "-2", "-3"... appended while a file of
// that stem exists in `dir` (at most 99 tries; the last one is returned
// anyway: the runner creates the output new and then refuses it).
std::string uniqueRunStem(RunFileAccess &files, const std::string &dir, jl::WallTime now,
                          const jl::LocalCalendar &calendar, const char *prefix = kRunFilePrefix,
                          jl::path::Style style = jl::path::kNative);

// Writes <dir>/<stem>.run through <stem>.tmp, replacing one that is there.
// False, with `error`, when it could not.
bool writeRunFile(RunFileAccess &files, const std::string &dir, const std::string &stem, const RunFile &file,
                  std::string &error, jl::path::Style style = jl::path::kNative);

// Reads <dir>/<name> (at most 32 MB). False, with `error`.
bool readRunOutput(RunFileAccess &files, const std::string &dir, const std::string &name, std::string &text,
                   std::string &error, jl::path::Style style = jl::path::kNative);

// Deletes <stem>.run, <stem>.json and <stem>.tmp in `dir`. Returns how many
// were deleted.
size_t deleteRunFiles(RunFileAccess &files, const std::string &dir, const std::string &stem,
                      jl::path::Style style = jl::path::kNative);

// writeRunFile and deleteRunFiles, for startTagWriteRun. `files` has to
// outlive it.
RunFileStore runFileStore(RunFileAccess &files, jl::path::Style style = jl::path::kNative);

// --- leftovers ---

// The process `pid` started at `start` and has not ended (one that can still
// be opened may have).
using LivenessCheck = std::function<bool(std::int64_t pid, const ProcessStartTime &start)>;
// A live process of this user that has `path` open (a provisional run's
// output): its pid and start time. False when there is none. Never this
// process. One whose stdout is the file goes first, then the leader of a
// process group where there are any, then the lowest pid. A mere reader
// counts too: it keeps the lane held, the safe side.
using OutputWriterLookup = std::function<bool(const std::string &path, std::int64_t &pid, ProcessStartTime &start)>;

struct LeftoverRun {
    std::string stem;
    RunFile file;  // a provisional one adopted: pid and start of the output's writer
    bool byOutput = false;  // adopted through its output's writer (a provisional run file)
    // Finish only: the output's text, or why it could not be read.
    std::string output;
    std::string outputError;
};

struct LeftoverScan {
    std::vector<LeftoverRun> adopt;   // live
    std::vector<LeftoverRun> finish;  // ended; files still in place
    std::vector<std::string> swept;   // names deleted
    std::vector<std::string> notes;   // one per deleted name: "<name>: <why>"
    std::string error;                // the directory could not be listed (a missing one is not an error)
};

// See the top of this file. Stems are visited in name order. Without `live`
// or `writer` every run that would ask it counts as ended.
LeftoverScan scanLeftoverRuns(RunFileAccess &files, const std::string &dir, const LivenessCheck &live,
                              const OutputWriterLookup &writer, jl::path::Style style = jl::path::kNative);

// --- results ---

// The envelope of a run whose exit code is unknown (see the top of this
// file). `readError` non-empty: the output could not be read (E_NO_CLI).
EnvelopeResult parseDetachedOutput(std::string_view text, const std::string &readError = std::string());

struct RunSummary {
    MutationOutcome outcome;
    std::vector<std::string> reverted;  // resume: ids that ended approved again (failures)
};

RunSummary summarizeRun(CliCommand command, const std::vector<MutationRoot> &roots, const EnvelopeResult &envelope,
                        jl::path::Style style = jl::path::kNative);

// The tooltip and console text of a reverted root (after "resume: ").
extern const char *const kResumeRevertedText;

// --- the tracker ---

enum class RunState {
    Starting,
    Running,
    Adopted,
    Exited,
};

struct TrackedRun {
    std::string stem;
    CliCommand command = CliCommand::Execute;
    RunState state = RunState::Starting;
    std::int64_t pid = 0;
    ProcessStartTime start;
    std::vector<std::string> ids;
    std::vector<std::string> rootPaths;
    RunFollowUps followUps;  // as the run file holds them
};

class ExecuteTracker {
public:
    // A new own run (Starting). False when `stem` is already tracked or
    // `ids` is empty.
    bool begin(const std::string &stem, CliCommand command, std::vector<std::string> ids,
               std::vector<std::string> rootPaths = {}, RunFollowUps followUps = {});
    // Starting -> Running.
    bool spawned(const std::string &stem, std::int64_t pid, const ProcessStartTime &start);
    // A leftover live run (Adopted), with the run file's follow-ups. False
    // when `stem` is already tracked.
    bool adopt(const std::string &stem, const RunFile &file);
    // Running or Adopted -> Exited.
    bool exited(const std::string &stem);
    // Forgets the run, whatever its state.
    bool remove(const std::string &stem);

    const TrackedRun *find(const std::string &stem) const;
    const std::vector<TrackedRun> &runs() const { return runs_; }
    bool empty() const { return runs_.empty(); }
    // The roots of every tracked run, each once, in run order.
    std::vector<std::string> liveRunIds() const;

private:
    TrackedRun *findMutable(const std::string &stem);
    std::vector<TrackedRun> runs_;
};

JL_COMPONENT_END
