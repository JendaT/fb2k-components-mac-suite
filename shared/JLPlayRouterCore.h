//
//  JLPlayRouterCore.h
//  JL components, shared
//
//  The play router's core under the name components include it by: all of it is core/common/PlayRouterCore.h, whose
//  header explains it. shared/JLPlayRouter.h binds it to the SDK.
//
//  The version is here, not there: SimPlaylist's Scripts/check_shared_versions.sh builds two copies of this file that
//  differ in it, and loads both into one process. That needs its line as it is, one inline function that uses it, and
//  the two visibility pragmas (D218). It sees this file only. That two components' copies of core/common keep to their
//  own code as well is checked by shared/mac/tests/SharedVersionsTests.cpp, and on a built component by
//  shared/scripts/check_services.sh. A change in core/common/PlayRouterCore.h that alters behaviour bumps the version.
//

#pragma once

#include "common/PlayRouterCore.h"

#include <string>

#pragma GCC visibility push(hidden)

namespace jl_router {
inline namespace v1 {

using namespace jl::router;

inline constexpr int kRouterVersion = 1;

// The Browser lock's name: "JL Browser: plays in Now Playing (router 1)".
inline std::string lockName() {
    return jl::router::lockName(kRouterVersion);
}

}  // namespace v1
}  // namespace jl_router

#pragma GCC visibility pop
