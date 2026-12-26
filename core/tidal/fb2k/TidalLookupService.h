//
//  TidalLookupService.h
//
//  jl_tidal_lookup (shared/jl_tidal_api.h) on the engine of tidal/LookupEngine.h
//

#pragma once

#include <SDK/foobar2000.h>
#include "../../../shared/jl_tidal_api.h"
#include "tidal/LookupEngine.h"

JL_COMPONENT_BEGIN(tidal)

/// The one of this run. Any thread.
LookupEngine &lookupEngine();

/// What the component registers answers from lookupEngine().
jl_tidal_lookup::ptr makeLookupService(LookupEngine &engine);

JL_COMPONENT_END
