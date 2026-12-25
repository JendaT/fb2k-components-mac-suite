//
//  IntakeTagWriteRun.h
//  foo_jl_intake
//
//  One real `tag-apply` (class TagWrite) with its run file (tag plan "CLI
//  calls", the run file bullet; IntakeExecuteTracker "Tag writes"). A
//  tag write is never killed, so it may outlive foobar2000: like a
//  detached execute run it writes its stdout to <stem>.json in the cache
//  folder (stderr to /dev/null), under a run file <stem>.run that names
//  the form, the release and the album, written before the spawn without
//  a pid and rewritten with the pid and start time once the child exists.
//  The next session adopts a run that is still going and finishes one
//  that ended (Integration/IntakeTagFlow, through scanLeftoverRuns).
//
//  startTagWriteRun (call it on a serial lane):
//   1. writes the provisional run file; when it can't, nothing starts;
//   2. starts the call: output to <stem>.json, stderr to /dev/null, the
//      budget IntakeTagAddress tagCallLimits gives (the 10 s report, never
//      killed, no cap, not even by cancelReadLane);
//   3. on spawn: the full run file (pid, start time), then `spawned`;
//   4. `report` at the 10 s budget, `done` at the exit, both on `callbacks`.
//  The caller deletes the run files once it has applied the result
//  (RunFileStore::remove); after on_quit it leaves them for the next session.
//  A refused request deletes the provisional run file and returns false.
//
//  Thread-safety: may be called from any thread; the handlers run on
//  `callbacks`.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "intake/IntakeCliRunner.h"
#include "intake/IntakeRunFile.h"

JL_COMPONENT_BEGIN(intake)

// The run files on the disk (IntakeExecuteTracker writeRunFile and
// deleteRunFiles).
struct RunFileStore {
    // Writes <dir>/<stem>.run, replacing one that is there. False, with
    // `error`, when it could not.
    std::function<bool(const std::string &dir, const std::string &stem, const RunFile &file, std::string &error)> write;
    std::function<void(const std::string &dir, const std::string &stem)> remove;
};

struct TagWriteRunSpec {
    std::string directory;  // the output directory (production: ~/Library/Caches/foo_jl_intake)
    std::string stem;       // tagwrite-<token> (uniqueRunStem with kTagWriteRunPrefix)
    RunFile file;           // command TagApply, the form, ids or release dir, undo id, label
    ProcessLimits limits;   // tagCallLimits(request) in production
};

struct TagWriteRunHandlers {
    // The child exists: its pid, whether the full run file was written (and
    // why not).
    std::function<void(std::int64_t pid, bool runFileWritten, const std::string &error)> spawned;
    std::function<void()> report;               // the budget passed; still running, not stopped
    std::function<void(CliResult &&result)> done;
};

bool startTagWriteRun(ProcessService &processes, const CliHost &host, const RunFileStore &files,
                      const CliConfig &config, const CliRequest &request, const TagWriteRunSpec &spec,
                      std::shared_ptr<Lane> callbacks, TagWriteRunHandlers handlers, std::string &refusal);

JL_COMPONENT_END
