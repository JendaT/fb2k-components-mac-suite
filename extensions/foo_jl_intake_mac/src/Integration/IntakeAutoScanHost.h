//
//  IntakeAutoScanHost.h
//  foo_jl_intake
//
//  The session's auto-scan (IntakeAutoScanDriver) with this Mac's mounts,
//  links and FSEvents ids; its scans go to IntakeActions.
//

#pragma once

#include "../Core/IntakeNames.h"
#include "intake/IntakeAutoScanDriver.h"

namespace intake JL_HIDDEN {

// Leaked on purpose: tasks may run after on_quit.
AutoScanDriver &autoScanDriver();

} // namespace intake
