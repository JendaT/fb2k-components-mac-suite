//
//  SearchElementPolicyTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchElementPolicy.h (unified-search design 2.1, U1-2): searchElementMatches takes jl_search exactly, and
//  no other case, alias, prefix or SimPlaylist name. U3-1: resultsShown, each input alone turning it off, and the
//  dismissed text kept or cleared by an edit. S43: Back's target, the Delete repeats after it, and the Show key, each
//  part of it alone making another Show.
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

void testBackTarget() {
    g_context = "backTarget";
    CHECK(backTarget(true, true, false, true) == BackTarget::Row, "after a row's Show, its row");
    CHECK(backTarget(true, false, false, false) == BackTarget::Field, "after Return or Show all, the field");
    CHECK(backTarget(true, false, false, true) == BackTarget::Field, "whatever rows there are");
    CHECK(backTarget(true, true, true, true) == BackTarget::Field, "an edit since: the field");
    CHECK(backTarget(true, true, false, false) == BackTarget::Field, "the row gone: the field");
    for (int bits = 0; bits < 8; bits++) {
        CHECK(backTarget(false, bits & 1, bits & 2, bits & 4) == BackTarget::None, "no held Show: nowhere");
    }
}

void testDeleteRepeats() {
    g_context = "DeleteRepeats";
    constexpr bool kDown = true, kUp = false, kDelete = true, kOther = false, kRepeat = true, kFresh = false;
    DeleteRepeats keys;
    CHECK(!keys.swallows(kDown, kDelete, kRepeat), "with no Back a repeat deletes as ever");
    keys.back();
    CHECK(keys.swallowing(), "after a Back");
    CHECK(keys.swallows(kDown, kDelete, kRepeat), "the held key's repeat");
    CHECK(keys.swallows(kDown, kDelete, kRepeat), "and the next");
    CHECK(!keys.swallows(kUp, kDelete, kFresh), "its key-up isn't swallowed");
    CHECK(!keys.swallowing(), "and ends it");
    CHECK(!keys.swallows(kDown, kDelete, kRepeat), "a later press's repeats delete");
    keys.back();
    CHECK(!keys.swallows(kDown, kDelete, kFresh), "a fresh Delete deletes");
    CHECK(!keys.swallows(kDown, kDelete, kRepeat), "and so do its repeats");
    keys.back();
    CHECK(!keys.swallows(kDown, kOther, kFresh), "a typed letter goes in");
    CHECK(!keys.swallowing(), "and ends it");
    keys.back();
    CHECK(!keys.swallows(kDown, kOther, kRepeat), "another key's repeat isn't a Delete's");
    CHECK(!keys.swallowing(), "and ends it");
}

void testShowKey() {
    g_context = "ShowKey";
    ShowKey results;
    results.source = 1;
    results.scope = 1;
    results.generation = 5;
    results.text = "abc";
    CHECK(sameShow(results, results), "the same Show");
    CHECK(!sameShow(std::nullopt, results), "none made yet");
    const auto other = [&](const char *what, auto change) {
        ShowKey asked = results;
        change(asked);
        CHECK(!sameShow(results, asked), what);
    };
    other("another text", [](ShowKey &k) { k.text = "abd"; });
    other("another source marked", [](ShowKey &k) { k.source = 0; });
    other("another scope", [](ShowKey &k) { k.scope = 2; });
    other("another engine", [](ShowKey &k) { k.engine = 1; });
    other("a new search of the same text", [](ShowKey &k) { k.generation = 6; });
    other("a row's Show", [](ShowKey &k) { k.what = ShowKey::What::Rows; });
    other("another kind", [](ShowKey &k) { k.kind = 1; });
    other("another id", [](ShowKey &k) { k.id = "x"; });
    other("more rows held", [](ShowKey &k) { k.count = 6; });
    other("a rebuilt corpus", [](ShowKey &k) { k.corpus = 2; });
    other("another sort pattern", [](ShowKey &k) { k.sort = "%date%"; });
    ShowKey unsearched = results;
    unsearched.generation = 0;
    CHECK(!sameShow(unsearched, unsearched), "a source not searched yet: never the same");
}

}  // namespace

int main() {
    testResultsShown();
    testDismissedAfterEdit();
    testBackTarget();
    testDeleteRepeats();
    testShowKey();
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
