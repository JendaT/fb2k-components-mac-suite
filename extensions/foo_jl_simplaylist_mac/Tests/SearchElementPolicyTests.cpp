//
//  SearchElementPolicyTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchElementPolicy.h (unified-search design 2.1, U1-2): searchElementMatches takes jl_search exactly, and
//  no other case, alias, prefix or SimPlaylist name. U3-1: resultsShown, each input alone turning it off, and the
//  dismissed text kept or cleared by an edit.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchElementPolicy.h"
#include "TestHarness.h"

namespace {

void testResultsShown() {
    g_context = "resultsShown";
    CHECK(resultsShown(true, "abc", "", true), "text, focus, something to show");
    CHECK(!resultsShown(true, "", "", true), "no text");
    CHECK(!resultsShown(true, "abc", "abc", true), "the dismissed text");
    CHECK(resultsShown(true, "abcd", "abc", true), "a text past the dismissed one");
    CHECK(resultsShown(true, "ab", "abc", true), "a shorter one");
    CHECK(!resultsShown(false, "abc", "", true), "focus elsewhere");
    CHECK(!resultsShown(true, "abc", "", false), "nothing to show");
    CHECK(!resultsShown(false, "", "abc", false), "none of them");
}

void testDismissedAfterEdit() {
    g_context = "dismissedAfterEdit";
    CHECK(dismissedAfterEdit("abc", "abc") == "abc", "the same text: still dismissed");
    CHECK(dismissedAfterEdit("abc", "abcd").empty(), "another text: cleared");
    CHECK(dismissedAfterEdit("abc", "").empty(), "emptied: cleared, so typing it again shows it");
    CHECK(dismissedAfterEdit("", "abc").empty(), "nothing dismissed stays so");
    CHECK(resultsShown(true, "abc", dismissedAfterEdit(dismissedAfterEdit("abc", ""), "abc"), true),
          "Return, the field cleared, the text typed again: shown");
}

}  // namespace

int main() {
    testResultsShown();
    testDismissedAfterEdit();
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
