//
//  SearchElementPolicyTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchElementPolicy.h (unified-search design 2.1, U1-2): searchElementMatches takes jl_search exactly, and
//  no other case, alias, prefix or SimPlaylist name.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchElementPolicy.h"
#include "TestHarness.h"

int main() {
    g_context = "searchElementMatches";
    CHECK(searchElementMatches("jl_search"), "the name");
    CHECK(!searchElementMatches("JL_SEARCH"), "another case");
    CHECK(!searchElementMatches("jl_search "), "a trailing space");
    CHECK(!searchElementMatches("jl_searc"), "a prefix of it");
    CHECK(!searchElementMatches("jl_search_bar"), "a longer name");
    CHECK(!searchElementMatches("simplaylist"), "SimPlaylist's own name");
    CHECK(!searchElementMatches(""), "empty");
    CHECK(!searchElementMatches(nullptr), "null");
    TEST_MAIN_END();
}
