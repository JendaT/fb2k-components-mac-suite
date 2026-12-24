//
//  SearchElementPolicyTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/SearchElementPolicy.h (unified-search design 2.1, U1-2): searchElementMatches takes jl_search exactly, and
//  no other case, alias, prefix or SimPlaylist name. U3-1: resultsShown, each input alone turning it off, and the
//  dismissed text kept or cleared by an edit. S43: Back's target, the Delete repeats after it, and the Show key, each
//  part of it alone making another Show. The search mode (S43, K2): the setting's values, what a count says to a settle,
//  when Instant applies with each condition alone turning it off, the cover between two counts, and the settle's state.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/SearchElementPolicy.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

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
    other("a year's, genre's or BPM's", [](ShowKey &k) { k.what = ShowKey::What::Tag; });
    other("another kind", [](ShowKey &k) { k.kind = 1; });
    other("another id", [](ShowKey &k) { k.id = "x"; });
    other("more rows held", [](ShowKey &k) { k.count = 6; });
    other("a rebuilt corpus", [](ShowKey &k) { k.corpus = 2; });
    other("another sort pattern", [](ShowKey &k) { k.sort = "%date%"; });
    ShowKey unsearched = results;
    unsearched.generation = 0;
    CHECK(!sameShow(unsearched, unsearched), "a source not searched yet: never the same");
}

void testSearchMode() {
    g_context = "search_mode";
    CHECK(searchModeOf(0) == SearchMode::Preview, "0: Preview");
    CHECK(searchModeOf(1) == SearchMode::Instant, "1: Instant");
    for (int64_t other : {int64_t(-1), int64_t(2), INT64_MAX, INT64_MIN}) {
        CHECK(searchModeOf(other) == SearchMode::Preview, "any other value: Preview");
    }
    CHECK(kInstantMaxHits == 15000, "the ceiling");
    CHECK(kInstantShowDelayMs == 300, "the pause");
    CHECK(kInstantMinChars == 2, "the shortest text");
}

void testInstantApplies() {
    g_context = "instantHits";
    CHECK(instantHits(true, std::nullopt) == InstantHits::Pending, "not said yet");
    CHECK(instantHits(false, std::nullopt) == InstantHits::Over, "ended with no exact total: over");
    CHECK(instantHits(false, 0) == InstantHits::Under, "no tracks");
    CHECK(instantHits(false, 15000) == InstantHits::Under, "at the ceiling");
    CHECK(instantHits(false, 15001) == InstantHits::Over, "one more");
    CHECK(instantHits(true, 15000) == InstantHits::Under, "an exact total counts while the search runs");

    g_context = "instantApplies";
    InstantConditions now;
    now.mode = SearchMode::Instant;
    now.browsingOn = now.elementVisible = now.browserVisible = now.localMarked = true;
    now.hits = InstantHits::Under;
    CHECK(instantApplies(now) && !instantOverCeiling(now), "every condition met");
    const auto without = [&](const char *what, auto change) {
        InstantConditions other = now;
        change(other);
        CHECK(!instantPossible(other) && !instantApplies(other) && !instantOverCeiling(other) &&
                  !instantUncovered(other, InstantHits::Under, false, false),
              what);
    };
    without("Preview", [](InstantConditions &c) { c.mode = SearchMode::Preview; });
    without("Browsing off", [](InstantConditions &c) { c.browsingOn = false; });
    without("the element on a hidden page", [](InstantConditions &c) { c.elementVisible = false; });
    without("no Browser panel to see", [](InstantConditions &c) { c.browserVisible = false; });
    without("a remote source marked", [](InstantConditions &c) { c.localMarked = false; });
    CHECK(!instantApplies(InstantConditions()), "nothing read yet");

    InstantConditions over = now;
    over.hits = InstantHits::Over;
    CHECK(instantPossible(over) && !instantApplies(over) && instantOverCeiling(over), "over the ceiling: Preview, and said so");
    InstantConditions pending = now;
    pending.hits = InstantHits::Pending;
    CHECK(instantApplies(pending) && !instantOverCeiling(pending), "until the count is in it applies");
    InstantConditions rows = now;
    rows.rowsFocused = true;
    CHECK(instantPossible(rows) && !instantApplies(rows), "a row selected whose source is under the ceiling: Preview");
    InstantConditions rowsOver = over;
    rowsOver.rowsFocused = true;
    CHECK(!instantApplies(rowsOver) && instantOverCeiling(rowsOver), "over it the line still says so from the rows");

    g_context = "instantUncovered";
    for (const bool covered : {false, true}) {
        for (const bool paused : {false, true}) {
            CHECK(instantUncovered(now, InstantHits::Over, covered, paused), "under the ceiling, whatever came before");
            CHECK(instantUncovered(pending, InstantHits::Pending, covered, paused), "the first count awaited: not covered");
            CHECK(instantUncovered(pending, InstantHits::Under, covered, paused), "the last one under: still not covered");
            CHECK(!instantUncovered(rows, InstantHits::Under, covered, paused), "the focus in the rows: they stay");
        }
        CHECK(!instantUncovered(over, InstantHits::Under, covered, true), "over it, once the typing paused");
        CHECK(!instantUncovered(pending, InstantHits::Over, covered, true), "the last one over, paused");
    }
    CHECK(instantUncovered(over, InstantHits::Under, false, false), "over it at a key: not brought up yet");
    CHECK(instantUncovered(pending, InstantHits::Over, false, false), "nor by the last count");
    CHECK(!instantUncovered(over, InstantHits::Over, true, false), "typing on over it: still covered");
    CHECK(!instantUncovered(pending, InstantHits::Over, true, false), "and while the next count is awaited");
}

void testInstantSettle() {
    using Phase = InstantSettle::Phase;
    g_context = "the settle";
    InstantSettle settle;
    CHECK(settle.phase() == Phase::None && !settle.pending(), "none at first");
    CHECK(!settle.down(), "Down with none waits for nothing");
    const uint64_t first = settle.schedule(7);
    CHECK(settle.phase() == Phase::Scheduled && settle.pending() && settle.input() == 7, "scheduled, with the input so far");
    const uint64_t second = settle.schedule(8);
    CHECK(!settle.timer(first), "the next edit restarts it: the first timer does nothing");
    CHECK(settle.phase() == Phase::Scheduled, "still waiting");
    CHECK(settle.timer(second) && settle.phase() == Phase::Due && settle.pending(), "its own timer makes it due");
    CHECK(!settle.timer(second), "once");
    const uint64_t running = settle.run();
    CHECK(settle.phase() == Phase::Running && !settle.pending() && settle.input() == 8, "running");
    CHECK(settle.landed(running) == std::optional<bool>(false), "landed, the focus left alone");
    CHECK(settle.phase() == Phase::None && !settle.landed(running), "over, and lands once");

    g_context = "the settle: Down";
    const uint64_t timer = settle.schedule(0);
    CHECK(settle.down() && settle.phase() == Phase::Due && settle.toBrowser(), "a pending one is due now");
    CHECK(!settle.timer(timer), "its timer, still to come, does nothing");
    CHECK(settle.landed(settle.run()) == std::optional<bool>(true), "the focus goes to the Browser as it lands");
    settle.schedule(0);
    const uint64_t late = settle.run();
    CHECK(settle.down() && settle.phase() == Phase::Running, "a running one is waited for, not started again");
    CHECK(settle.landed(late) == std::optional<bool>(true), "and takes the focus along");
    settle.schedule(0);
    CHECK(!settle.toBrowser(), "the next one doesn't");

    g_context = "the settle: cancelled";
    const uint64_t pending = settle.schedule(0);
    settle.cancel();
    CHECK(settle.phase() == Phase::None && !settle.timer(pending), "a pending one: its timer does nothing");
    settle.schedule(0);
    const uint64_t dropped = settle.run();
    settle.cancel();
    CHECK(!settle.landed(dropped), "a running one: its outcome is nobody's");
    settle.schedule(0);
    const uint64_t next = settle.run();
    CHECK(!settle.landed(dropped) && settle.phase() == Phase::Running, "nor the next settle's");
    CHECK(settle.landed(next).has_value(), "which lands by its own");
}

}  // namespace

int main() {
    testResultsShown();
    testDismissedAfterEdit();
    testBackTarget();
    testDeleteRepeats();
    testShowKey();
    testSearchMode();
    testInstantApplies();
    testInstantSettle();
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
