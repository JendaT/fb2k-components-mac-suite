//
//  HostServices.h
//  foo_simplaylist_mac
//
//  What core/simplaylist gets from the Mac: threads and timers, and the config.
//

#pragma once

#include "common/Executor.h"
#include "common/Settings.h"

namespace simplaylist {

// Neither is ever destroyed: exit() runs this image's static destructors, and work may still be queued then.
JL_HIDDEN jl::Executor &hostExecutor();
// ConfigHelper.h's reads and writes under the full keys, so a probe build's overlay and pins answer here too, and a store
// that fails at one of these is said on the console. While the overlay is on, erase stops there and takes away a text alone:
// a number keeps reading as before.
JL_HIDDEN jl::SettingsStore &hostSettings();

}  // namespace simplaylist
