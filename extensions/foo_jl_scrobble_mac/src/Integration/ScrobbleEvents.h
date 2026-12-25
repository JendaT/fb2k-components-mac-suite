//
//  ScrobbleEvents.h
//  foo_jl_scrobble_mac
//
//  The core's events as notifications
//

#pragma once

#include "scrobble/Scrobbler.h"

/// Posts them as long as the result lives
JL_HIDDEN std::shared_ptr<void> ScrobblePostEvents(jl::scrobble::Scrobbler &scrobbler);
