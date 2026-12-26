//
//  IntakeLoaderServices.h
//  foo_jl_intake
//
//  What IntakeLoader (core) needs of the Mac.
//

#pragma once

#include "IntakeNames.h"
#include "intake/IntakeLoader.h"

namespace intake JL_HIDDEN {

// Settings with a ProcessRunner of their own, the disk, the symlink reader and
// the clock. The rest is the caller's to fill in.
LoaderSettings loaderSettingsOnMac();

} // namespace intake
