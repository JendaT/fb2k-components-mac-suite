//
//  SharedStreamCache.h
//  foo_jl_tidal_mac
//
//  The one cache of resolved streams
//

#pragma once

#include "TidalNamespace.h"
#include "tidal/StreamCache.h"

namespace tidal {

// Never destroyed: requests may end while the program does.
inline StreamCache &sharedStreamCache() {
    static StreamCache *const cache = new StreamCache;
    return *cache;
}

} // namespace tidal
