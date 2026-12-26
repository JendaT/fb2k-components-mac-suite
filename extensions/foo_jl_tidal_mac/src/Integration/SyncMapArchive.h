//
//  SyncMapArchive.h
//  foo_jl_tidal_mac
//
//  The file of tidal/SyncMapStore.h on the Mac: a keyed archive
//

#pragma once

#import <Foundation/Foundation.h>
#include "tidal/SyncMapStore.h"

namespace tidal {

/// tidal_sync_map.plist in foobar2000's profile.
JL_HIDDEN jl::tidal::SyncMapFile syncMapFile();

/// The same archive at a path of the caller's.
JL_HIDDEN jl::tidal::SyncMapFile archivedSyncMapFile(std::function<std::string()> path);

/// Where the file is in the user's Library. Older builds had it in Application
/// Support, from where it is copied once.
JL_HIDDEN std::string syncMapPath(NSString *library, NSString *applicationSupport);

} // namespace tidal
