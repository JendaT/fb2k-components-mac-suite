//
//  SharedDashCache.h
//  foo_jl_tidal_mac
//
//  The one cache of assembled DASH tracks, on NSURLSession
//

#pragma once

#include "../Core/TidalNamespace.h"
#include "tidal/DashCache.h"

namespace tidal {

/// Never destroyed: downloads may end while the program does.
JL_HIDDEN DashCache &sharedDashCache();

/// Its services. The segments have a session of their own.
JL_HIDDEN DashServices dashServices();

} // namespace tidal
