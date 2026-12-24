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
//  startTagWriteRun (call it on a serial queue that is not the runner's):
//   1. writes the provisional run file; when it can't, nothing starts;
//   2. starts the call: output to <stem>.json, stderr to /dev/null, the
//      budget IntakeTagAddress tagCallLimits gives (the 10 s report, never
//      killed, no cap, not even by cancelReadLane);
//   3. on spawn: the full run file (pid, start time), then `spawned`;
//   4. `report` at the 10 s budget, `done` at the exit, both on `queue`.
//  The caller deletes the run files once it has applied the result
//  (deleteRunFiles); after on_quit it leaves them for the next session.
//  A refused request deletes the provisional run file and returns false.
//
//  Thread-safety: may be called from any thread; the handlers run on
//  `queue`.
//

#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

#include "IntakeCliRunner.h"
#include "IntakeExecuteTracker.h"
#include "IntakeNames.h"

namespace intake JL_HIDDEN {

struct TagWriteRunSpec {
    std::string directory;  // the output directory (production: ~/Library/Caches/foo_jl_intake)
    std::string stem;       // tagwrite-<token> (uniqueRunStem with kTagWriteRunPrefix)
    RunFile file;           // command TagApply, the form, ids or release dir, undo id, label
    ProcessLimits limits;   // tagCallLimits(request) in production
};

struct TagWriteRunHandlers {
    // The child exists: its pid, whether the full run file was written (and
    // why not).
    std::function<void(pid_t pid, bool runFileWritten, const std::string &error)> spawned;
    std::function<void()> report;               // the budget passed; still running, not stopped
    std::function<void(CliResult &&result)> done;
};

bool startTagWriteRun(ProcessRunner &runner, const CliConfig &config, const CliRequest &request,
                      const TagWriteRunSpec &spec, dispatch_queue_t _Nonnull queue, TagWriteRunHandlers handlers,
                      std::string &refusal);

} // namespace intake
