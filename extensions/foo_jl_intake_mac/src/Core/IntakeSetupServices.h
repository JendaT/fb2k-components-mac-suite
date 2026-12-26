//
//  IntakeSetupServices.h
//  foo_jl_intake
//
//  What the setup sheet's flow (IntakeSetupController) needs of the Mac.
//

#pragma once

#include "IntakeNames.h"
#include "intake/IntakeSetupController.h"

namespace intake JL_HIDDEN {

// A ProcessRunner of its own, IntakeSetupFiles for the disk, and
// CFAbsoluteTimeGetCurrent, the sheet's clock.
SetupServices setupServicesOnMac();

} // namespace intake
