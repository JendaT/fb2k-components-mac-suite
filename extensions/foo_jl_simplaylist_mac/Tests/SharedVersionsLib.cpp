//
//  SharedVersionsLib.cpp
//  foo_simplaylist_mac
//
//  The router side of Scripts/check_shared_versions.sh (p7-design K16, D218's hygiene at run time): a dylib built from
//  one copy of shared/JLPlayRouterCore.h, found through -I, that reports the router version it was built with, twice:
//  the constant, which the compiler folds in, and the lock's name through jl_router::lockName(), an inline function the
//  dynamic loader would coalesce with another dylib's if the header let it be exported. The script builds it at -O0,
//  so that call stays a call. Tests/SharedVersionsPasteboardLib.mm is the same for shared/jl_pasteboard.h, and
//  Tests/SharedVersionsKindsLib.cpp for shared/jl_playlist_kinds.h, under the same two names.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a suite binary of it.
//

#include "JLPlayRouterCore.h"

#include <string>

extern "C" __attribute__((visibility("default"))) int jl_shared_versions_constant() {
    return jl_router::kRouterVersion;
}

extern "C" __attribute__((visibility("default"))) const char *jl_shared_versions_name() {
    static std::string name;
    name = jl_router::lockName();
    return name.c_str();
}
