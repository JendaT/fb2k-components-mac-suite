//
//  SharedVersionsKindsLib.cpp
//  foo_simplaylist_mac
//
//  The playlist kinds side of Scripts/check_shared_versions.sh (p7-design K16, D218's hygiene at run time; display-
//  profiles design A.6): a dylib built from one copy of shared/jl_playlist_kinds.h, found through -I, that reports the
//  kinds version it was built with, twice: the constant, which the compiler folds in, and jl_kinds::versionName(), an
//  inline function the dynamic loader would coalesce with another dylib's if the header let it be exported. The script
//  builds it at -O0, so that call stays a call. The router's Tests/SharedVersionsLib.cpp pattern, under the same two
//  names.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a suite binary of it.
//

#include "jl_playlist_kinds.h"

#include <string>

extern "C" __attribute__((visibility("default"))) int jl_shared_versions_constant() {
    return jl_kinds::kPlaylistKindsVersion;
}

extern "C" __attribute__((visibility("default"))) const char *jl_shared_versions_name() {
    static std::string name;
    name = jl_kinds::versionName();
    return name.c_str();
}
