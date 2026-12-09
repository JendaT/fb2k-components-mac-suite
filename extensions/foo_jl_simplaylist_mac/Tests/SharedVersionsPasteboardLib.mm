//
//  SharedVersionsPasteboardLib.mm
//  foo_simplaylist_mac
//
//  The pasteboard side of Scripts/check_shared_versions.sh (p7-design K16, D218's hygiene at run time): a dylib built
//  from one copy of shared/jl_pasteboard.h, found through -I, that reports the pasteboard version it was built with,
//  twice: the constant, which the compiler folds in, and an entity's "v" as jl_pb::entitiesPlist() writes it, an inline
//  function the dynamic loader would coalesce with another dylib's if the header let it be exported. The script builds
//  it at -O0, so that call stays a call.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a suite binary of it.
//

#include "jl_pasteboard.h"

#include <string>

extern "C" __attribute__((visibility("default"))) int jl_shared_versions_constant() {
    return jl_pb::kPasteboardVersion;
}

extern "C" __attribute__((visibility("default"))) const char *jl_shared_versions_name() {
    static std::string name;
    jl_pb::Entity entity;
    entity.kind = @"track";
    entity.location = @"tidal://track/1";
    NSArray *plist = jl_pb::entitiesPlist(@"drag", {entity});
    NSDictionary *first = plist.firstObject;
    name = "entities (pasteboard " + std::to_string([first[@"v"] intValue]) + ")";
    return name.c_str();
}
