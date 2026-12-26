//
//  BrowserHistoryTests.cpp
//  foo_simplaylist_mac
//
//  BrowserHistory.h (unified-search design S52): which screens a Show keeps, what Back goes to and in which order,
//  fills while typing, the same list again, an undo in between, the cap, and what a check reads.
//

#include "simplaylist/BrowserHistory.h"
#include "TestHarness.h"

#include <algorithm>
#include <string>
#include <vector>

using namespace jl::simplaylist;
namespace router = jl::router;

namespace {

using Tracks = std::vector<uint64_t>;
using Screen = BrowserScreen<Tracks>;

TrackSet setOf(const Tracks &tracks) {
    TrackSet set;
    for (uint64_t track : tracks) set.add(track);
    return set;
}

// The Browser with its history, driven as fb2k/BrowsingVerbs.cpp drives it; reads has a letter for each read of a check.
struct Browser {
    Tracks tracks;
    router::Origin origin;
    TrackSet shownSet;
    std::optional<size_t> focus;
    BrowserHistory<Tracks> history;
    size_t hashLimit = SIZE_MAX;  // a longer list has no set
    uint64_t now = 0;
    std::string reads;

    bool holdsShow() const { return setOf(tracks) == shownSet; }
    std::optional<TrackSet> setNow() const {
        return tracks.size() <= hashLimit ? std::optional<TrackSet>(setOf(tracks)) : std::nullopt;
    }

    bool intact() {
        reads += 'i';
        return holdsShow();
    }
    size_t count() {
        reads += 'c';
        return tracks.size();
    }
    std::string entity() {
        reads += 'e';
        return origin.entity;
    }
    std::optional<TrackSet> set() {
        reads += 's';
        return setNow();
    }

    // Whether the screen before it was kept.
    bool show(const Tracks &next, const std::string &label, const std::string &entity = "query", ShowBy by = ShowBy::Asked) {
        const std::optional<TrackSet> incoming =
            next.size() <= hashLimit ? std::optional<TrackSet>(setOf(next)) : std::nullopt;
        reads.clear();
        const bool keeps = history.keepsCurrent(by, incoming, entity, now, *this);
        if (keeps) history.push(Screen{tracks, setNow(), origin, holdsShow(), focus});
        history.shown(by, now);
        tracks = next;
        shownSet = setOf(next);
        origin = router::Origin();
        origin.label = label;
        origin.entity = entity;
        origin.gen = now + 100 * (history.size() + 1);
        focus = 0;
        return keeps;
    }
    bool type(const Tracks &next, const std::string &label, uint64_t at) {
        now = at;
        return show(next, label, "query", ShowBy::Typing);
    }
    // The label of the screen that came back; "-" for none.
    std::string back() {
        const Screen *entry = history.target(setNow(), holdsShow());
        if (!entry) return "-";
        const Screen screen = *entry;
        history.wentTo(entry);
        tracks = screen.tracks;
        shownSet = setOf(tracks);
        origin = screen.origin;
        focus = screen.focus;
        return origin.label;
    }
};

void testBackThrough() {
    g_context = "three Shows, three times Back";
    Browser browser;
    CHECK(!browser.show({1, 2, 3}, "A"), "an empty Browser is no entry");
    CHECK(browser.reads == "c", "told by its count alone");
    CHECK(browser.history.empty() && browser.back() == "-", "so nothing to go back to");
    const uint64_t firstGen = browser.origin.gen;
    browser.focus = 2;
    CHECK(browser.show({4, 5}, "B"), "A kept");
    browser.focus = 1;
    std::reverse(browser.tracks.begin(), browser.tracks.end());  // sorted
    CHECK(browser.show({6}, "C"), "B kept");
    browser.tracks.push_back(7);  // edited
    browser.focus = std::nullopt;
    CHECK(browser.show({8, 9}, "D"), "C kept");
    CHECK_EQ(browser.history.size(), 3, "three entries");

    const Screen *top = browser.history.target(browser.setNow(), true);
    CHECK(top && !top->intact, "the edited one says so");
    CHECK(browser.back() == "C" && browser.tracks == Tracks({6, 7}) && !browser.focus, "C, with its edit");
    CHECK(browser.back() == "B" && browser.tracks == Tracks({5, 4}) && browser.focus == 1u, "B, as sorted, on its track");
    CHECK(browser.back() == "A" && browser.tracks == Tracks({1, 2, 3}) && browser.focus == 2u, "A");
    CHECK(browser.origin.gen == firstGen, "with its generation");
    CHECK(browser.history.empty() && browser.back() == "-", "then nothing");
}

void testTyping() {
    g_context = "typing: fills in a row";
    {
        Browser browser;
        browser.show({1}, "X");
        CHECK(browser.type({2}, "a", 0), "the first over X keeps it");
        CHECK(!browser.type({3}, "ab", 1000), "the next, 1 s on, doesn't keep the first");
        CHECK(browser.reads == "i", "told before anything else is read");
        CHECK(!browser.type({4}, "abc", 2000), "nor the one after");
        CHECK_EQ(browser.history.size(), 1, "one entry");
        CHECK(!browser.type({5}, "abcd", 4999), "just under 3 s");
        CHECK(browser.type({6}, "abcde", 7999), "one that stood 3 s is kept");
        CHECK(browser.back() == "abcd" && browser.back() == "X", "both come back");
    }
    g_context = "typing: an edited fill";
    {
        Browser browser;
        browser.show({1}, "X");
        browser.type({2}, "a", 0);
        browser.tracks.push_back(9);
        CHECK(browser.type({3}, "ab", 1000), "kept at 1 s");
    }
    g_context = "typing: then asked";
    {
        Browser browser;
        browser.show({1}, "X");
        browser.type({2}, "a", 0);
        browser.now = 1000;
        CHECK(browser.show({3}, "Album"), "an asked Show keeps the fill it was asked in");
    }
    g_context = "typing: Back, then typing on";
    {
        Browser browser;
        browser.show({1}, "X");
        browser.type({2}, "a", 0);
        browser.now = 1000;
        CHECK(browser.back() == "X", "X is back");
        CHECK(browser.type({3}, "ab", 1500), "a fill over what Back brought keeps it");
        CHECK(browser.back() == "X", "so X comes back again");
    }
}

void testSameAgain() {
    g_context = "the same again";
    Browser browser;
    browser.show({1, 2}, "A", "radio");
    CHECK(!browser.show({2, 1}, "A", "radio"), "the same set and entity: no entry");
    CHECK(browser.reads == "cies", "the set asked for last");
    CHECK(browser.show({1, 2}, "B", "artist"), "another entity: an entry");
    CHECK(browser.reads == "cie", "with no set asked for");
    browser.tracks.push_back(3);
    CHECK(browser.show({1, 2}, "B", "artist"), "after an edit: an entry");

    g_context = "a list too long to hash";
    Browser big;
    big.hashLimit = 2;
    big.show({1, 2, 3}, "A");
    CHECK(big.show({1, 2, 3}, "A"), "unknown counts as different");
    CHECK(big.reads == "c", "and nothing is hashed for it");
    CHECK(big.show({1, 2}, "B"), "the one before it, too");
    big.tracks = {1, 2, 3};
    CHECK(big.back() == "A", "an unknown set is never passed over");
}

void testSameTracks() {
    g_context = "an album, then its artist with the same tracks";
    Browser browser;
    browser.show({9}, "Search");
    browser.show({1, 2}, "Album", "album");
    browser.show({1, 2}, "Artist", "artist");
    CHECK(browser.back() == "Album", "Back gives the album, not the search before it");
}

void testUndo() {
    g_context = "after an undo of a Show";
    Browser browser;
    browser.show({1}, "A");
    browser.show({2}, "B");
    browser.show({3}, "C");
    browser.tracks = {2};  // the host's undo: B's tracks, C's origin
    CHECK(browser.back() == "A", "B is on screen already: passed over");
    CHECK(browser.history.empty(), "and gone");

    browser.show({2}, "B");
    browser.tracks = {1};
    CHECK(browser.back() == "A", "the only entry is the target all the same");
}

void testCap() {
    g_context = "the cap";
    Browser browser;
    for (uint64_t i = 0; i <= kBrowserHistoryMax + 1; i++) browser.show({i + 1}, std::to_string(i));
    CHECK_EQ(browser.history.size(), kBrowserHistoryMax, "no more than the cap");
    std::string last;
    for (std::string label = browser.back(); label != "-"; label = browser.back()) last = label;
    CHECK(last == "1", "the oldest went");
}

void testRefusedAndCleared() {
    g_context = "refused and cleared";
    Browser browser;
    browser.show({1}, "A");
    browser.show({2}, "B");
    const Screen *first = browser.history.target(browser.setNow(), true);
    CHECK(first == browser.history.target(browser.setNow(), true) && browser.history.size() == 1,
          "target alone, a refused write, changes nothing");
    browser.history.clear();
    CHECK(browser.history.empty() && !browser.history.target(browser.setNow(), true), "cleared");
}

}  // namespace

int main() {
    testBackThrough();
    testTyping();
    testSameAgain();
    testSameTracks();
    testUndo();
    testCap();
    testRefusedAndCleared();
    TEST_MAIN_END();
}
