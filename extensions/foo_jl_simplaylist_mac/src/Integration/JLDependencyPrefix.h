//
//  JLDependencyPrefix.h
//  foo_simplaylist_mac
//
//  This component's class name prefix for the suite's shared jl_dependency classes (docs/jl-dependency.md, step 1):
//  Objective-C class names are global to the process, so SimPlaylist's copies are SimPlDependencyManager and so on.
//  Included before any jl_dependency header.
//
//  Every SimPlaylist file that includes a jl_dependency header wraps that include in "#pragma GCC visibility
//  push(hidden)" and "pop" (p9-design N10), after the system headers it needs: the shared files' inline functions in
//  namespace jl_dep would otherwise be exported, and the dynamic loader coalesces exported weak definitions across
//  bundles (Scripts/check_shared_versions.sh), so another component's copy could run in place of this one's.
//

#pragma once

#define JL_DEPENDENCY_PREFIX SimPl
