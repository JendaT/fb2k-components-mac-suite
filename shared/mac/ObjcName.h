#pragma once
// Every component compiles its own copy of this folder, and Objective-C has one list of class names for the whole
// process. So a class here is declared as JL_OBJC_NAME(HttpDelegate), which is foo_jl_tidal_HttpDelegate in Tidal.
#ifndef JL_OBJC_PREFIX
#error "JL_OBJC_PREFIX is not defined: shared/core_sources.rb and shared/mac/CMakeLists.txt set it"
#endif
#define JL_OBJC_JOIN(prefix, name) prefix##_##name
#define JL_OBJC_EXPAND(prefix, name) JL_OBJC_JOIN(prefix, name)
#define JL_OBJC_NAME(name) JL_OBJC_EXPAND(JL_OBJC_PREFIX, name)
