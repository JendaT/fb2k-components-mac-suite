//
//  IntakeRunProcesses.h
//  foo_jl_intake
//
//  What the run tracker (IntakeExecuteTracker.h) asks the Mac about the
//  process of a run: whether it is still the one that was started, which one
//  writes an output, and when it ends.
//
//  Thread-safety: the functions are reentrant. ProcessExitWatch may be used
//  from any thread.
//

#pragma once

#include <dispatch/dispatch.h>
#include <sys/types.h>

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "IntakeNames.h"
#include "IntakeProcess.h"
#include "intake/IntakeExecuteTracker.h"

namespace intake JL_HIDDEN {

// readProcessStartTime(pid) (proc_pidinfo) succeeds and equals `start`.
bool processIsLive(std::int64_t pid, const ProcessStartTime &start);

// proc_listpidspath over this user's processes (not this one) whose start
// time can be read; ranked: stdout is the file, then a process group
// leader, then the lowest pid.
bool findOutputWriter(const std::string &path, std::int64_t &pid, ProcessStartTime &start);

// --- watching a process that is not (necessarily) our child ---

// Calls `onExit` once on `queue` when the process `pid` with start time
// `start` ends: a DISPATCH_SOURCE_TYPE_PROC NOTE_EXIT source, which works
// for any pid, plus one liveness check right after it is armed (a process
// that ended, or whose pid was reused, before that is reported at once).
// Then waitpid(pid) (WNOHANG unless the source saw the exit): it reaps the
// pid only when it is this process's child (tests); for an adopted run it
// fails with ECHILD, which is fine. Never signals anything. Destroying the watch, or cancel(),
// guarantees `onExit` does not run afterwards (unless it is running).
class ProcessExitWatch {
public:
    ProcessExitWatch(pid_t pid, const ProcessStartTime &start, dispatch_queue_t queue, std::function<void()> onExit,
                     LivenessCheck live = processIsLive);
    ~ProcessExitWatch();
    ProcessExitWatch(const ProcessExitWatch &) = delete;
    ProcessExitWatch &operator=(const ProcessExitWatch &) = delete;

    void cancel();
    pid_t pid() const { return pid_; }

    struct State;

private:
    pid_t pid_;
    std::shared_ptr<State> state_;
};

} // namespace intake
