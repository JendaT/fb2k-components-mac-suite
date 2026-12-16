//
//  SearchElementPolicy.h
//  foo_simplaylist_mac
//
//  The jl_search element's pure rules (unified-search design 2.1, U1-2): the layout name it answers to. An exact,
//  case-sensitive compare with jl_search, the compare JLMatchesLayoutName makes for SimPlaylist's own names, and no
//  aliases: an alias could never be dropped later.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchElementPolicyTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include <cstring>

inline constexpr const char *kSearchElementName = "jl_search";

inline bool searchElementMatches(const char *name) {
    return name != nullptr && std::strcmp(name, kSearchElementName) == 0;
}
