//
//  IntakeExitWatch.h
//  foo_jl_intake
//
//  Watching a process that need not be a child of this one: a run that an
//  earlier session of the player left. The system supplies three small parts
//  (ExitWatchSystem), and watchExit() keeps the rules:
//   - the watch is armed first, then the process is checked once: one that
//     ended before is reported at once;
//   - a pid with another start time was reused: its process has ended;
//   - the end is reported once, on the caller's lane;
//   - nothing is reported after cancel() or the watch's end, except by a
//     report that is running already.
//  A watched process is never signalled.
//
//  Thread-safety: any thread.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>

#include "common/Base.h"
#include "common/Executor.h"
#include "intake/IntakeExecuteTracker.h"  // LivenessCheck
#include "intake/IntakeProcessTypes.h"

JL_COMPONENT_BEGIN(intake)

class ExitWatch {
public:
    virtual ~ExitWatch() = default;
    virtual void cancel() = 0;
};

using WatchExit = std::function<std::unique_ptr<ExitWatch>(std::int64_t pid, const ProcessStartTime &start,
                                                           std::shared_ptr<Lane> lane, Task onExit)>;

struct ExitWatchSystem {
    // Calls `seen` on any thread when `pid` ends, also when it has ended
    // already, if the system can tell. The result holds the watch; letting go
    // of it must not wait for a running `seen`.
    std::function<std::shared_ptr<void>(std::int64_t pid, Task seen)> arm;
    LivenessCheck live;
    // On the lane, before the report (optional). `seen`: `arm` reported the
    // end; otherwise the check did, and the pid may be another process.
    std::function<void(std::int64_t pid, bool seen)> ended;
};

std::unique_ptr<ExitWatch> watchExit(const ExitWatchSystem &system, std::int64_t pid, const ProcessStartTime &start,
                                     std::shared_ptr<Lane> lane, Task onExit);

JL_COMPONENT_END
