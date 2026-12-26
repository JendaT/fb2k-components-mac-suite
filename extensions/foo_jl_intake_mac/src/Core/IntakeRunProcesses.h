//
//  IntakeRunProcesses.h
//  foo_jl_intake
//
//  What the run tracker (IntakeExecuteTracker.h) asks the Mac about the
//  process of a run: whether it is still the one that was started, which one
//  writes an output, and when it ends.
//
//  Thread-safety: the functions are reentrant.
//

#pragma once

#include <cstdint>
#include <string>

#include "IntakeNames.h"
#include "IntakeProcess.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeExitWatch.h"

namespace intake JL_HIDDEN {

// readProcessStartTime(pid) (proc_pidinfo) succeeds and equals `start`.
bool processIsLive(std::int64_t pid, const ProcessStartTime &start);

// proc_listpidspath over this user's processes (not this one) whose start
// time can be read; ranked: stdout is the file, then a process group
// leader, then the lowest pid.
bool findOutputWriter(const std::string &path, std::int64_t &pid, ProcessStartTime &start);

// The Mac's watchExit (IntakeExitWatch), for a process that is not
// (necessarily) our child.
const WatchExit &watchExitOnMac();

} // namespace intake
