//
//  IntakeRunFiles.h
//  foo_jl_intake
//
//  The Mac's disk for the run files (IntakeExecuteTracker.h RunFileAccess).
//
//  Thread-safety: stateless.
//

#pragma once

#include "IntakeNames.h"
#include "intake/IntakeExecuteTracker.h"

namespace intake JL_HIDDEN {

// lstat, O_NOFOLLOW and O_EXCL: no link is followed. A new folder is 0700, a
// run file 0600.
RunFileAccess &posixRunFileAccess();

} // namespace intake
