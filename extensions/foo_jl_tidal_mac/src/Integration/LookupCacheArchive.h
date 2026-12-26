//
//  LookupCacheArchive.h
//  foo_jl_tidal_mac
//
//  The file of tidal/LookupCache.h on the Mac: a binary property list
//

#pragma once

#import <Foundation/Foundation.h>
#include "tidal/LookupCache.h"

namespace tidal {

/// tidal_lookup_cache.plist in foobar2000's profile.
JL_HIDDEN jl::tidal::LookupCacheFile lookupCacheFile();

/// The same file at a path of the caller's.
JL_HIDDEN jl::tidal::LookupCacheFile archivedLookupCacheFile(std::function<jl::Result<std::string>()> path);

} // namespace tidal
