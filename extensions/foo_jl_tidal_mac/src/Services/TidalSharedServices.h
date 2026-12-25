//
//  TidalSharedServices.h
//  foo_jl_tidal_mac
//
//  The component's one set of tidal/TidalServices.h
//

#pragma once

#include "../Core/TidalNamespace.h"
#include "tidal/TidalServices.h"

namespace tidal {

/// On JLTidalAPI shared, the auth service's session and the settings. Never
/// destroyed: requests may end while the program does.
JL_HIDDEN const TidalServices &sharedServices();

} // namespace tidal
