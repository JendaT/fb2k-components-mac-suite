//
//  jl_playlist_kinds.h
//  JL components, shared
//
//  The playlist kinds contract under the name components include it by: all of it is core/common/PlaylistKinds.h, whose
//  header explains it.
//
//  The version is here, not there, for the reason given in shared/JLPlayRouterCore.h: SimPlaylist's
//  Scripts/check_shared_versions.sh builds two copies of this file that differ in its line, and needs one inline function
//  that uses it and the two visibility pragmas (D218). A change in core/common/PlaylistKinds.h that alters behaviour bumps
//  the version.
//

#pragma once

#include "common/PlaylistKinds.h"

#include <string>

#pragma GCC visibility push(hidden)

namespace jl_kinds {
inline namespace v1 {

using namespace jl::kinds;

inline constexpr int kPlaylistKindsVersion = 1;

// "jl.playlist.kinds (kinds 1)". Readers and writers log it once at start.
inline std::string versionName() {
    return std::string(kKindsKey) + " (kinds " + std::to_string(kPlaylistKindsVersion) + ")";
}

}  // namespace v1
}  // namespace jl_kinds

#pragma GCC visibility pop
