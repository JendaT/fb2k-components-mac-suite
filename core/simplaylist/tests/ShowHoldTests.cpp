//
//  ShowHoldTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/ShowHold.h (unified-search design S43): the order-free set hash, the set marks, and when the Browser holds a
//  Show: kept by a reorder and a tag change, ended by an insert, a removal, another Show and an undo to another list,
//  restored by a redo; what a check reads, in which order, and that a set change is hashed once. Pure C++, compiled
//  standalone; run by Scripts/build.sh.
//

#include "simplaylist/ShowHold.h"
#include "TestHarness.h"

#include <algorithm>
#include <string>
#include <vector>

using namespace jl::simplaylist;

namespace {

PlaylistRef refOf(uint8_t n) {
    PlaylistRef ref;
    ref.bytes[0] = n;
    ref.bytes[15] = 0x5A;
    return ref;
}

TrackSet setOf(const std::vector<uint64_t> &keys) {
    TrackSet set;
    for (uint64_t key : keys) set.add(key);
    return set;
}

// The Browser as the host and the router have it: its origin's generation, its tracks, its set mark; and what a check
// read of it, a letter a read.
struct Browser {
    std::optional<uint64_t> gen;
    std::vector<uint64_t> tracks;
    SetMarks marks;
    std::string reads;

    std::optional<uint64_t> generation() {
        reads += 'g';
        return gen;
    }
    uint64_t setMark() {
        reads += 'm';
        return marks.of(refOf(1));
    }
    uint64_t count() {
        reads += 'c';
        return tracks.size();
    }
    uint64_t setHash() {
        reads += 'h';
        return setOf(tracks).hash;
    }

    // The router's show(): a clear, an add and the origin with its generation.
    std::optional<ShowHold> show(uint64_t generation, const std::vector<uint64_t> &keys, bool hashed = true) {
        replace({});
        replace(keys);
        gen = generation;
        const TrackSet set = setOf(keys);
        return showHoldOf(generation, tracks.size(), keys.size(),
                          hashed ? std::optional<uint64_t>(set.hash) : std::nullopt, marks.of(refOf(1)));
    }
    // An added, removed or replaced event with this result.
    void replace(std::vector<uint64_t> keys) {
        tracks = std::move(keys);
        marks.changed(refOf(1));
    }
    // A reorder: no set event.
    void sort() { std::reverse(tracks.begin(), tracks.end()); }

    bool holds(ShowHold &hold) {
        reads.clear();
        return holdsShow(hold, *this);
    }
};

const std::vector<uint64_t> kTracks{11, 12, 13, 14};

void testTrackSet() {
    g_context = "track set";
    CHECK(setOf({1, 2, 3}) == setOf({3, 1, 2}), "the order doesn't count");
    CHECK(!(setOf({1, 2, 3}) == setOf({1, 2, 4})), "another track");
    CHECK(!(setOf({1, 2}) == setOf({1, 2, 3})), "one more");
    CHECK(!(setOf({1, 1, 2}) == setOf({1, 2, 2})), "a track in twice counts twice");
    CHECK(!(setOf({1, 4}) == setOf({2, 3})), "keys with the same plain sum");
    CHECK(!(setOf({10, 20, 30}) == setOf({11, 19, 30})), "and near ones");
    CHECK(setOf({}) == TrackSet{}, "none");
    CHECK_EQ(setOf({5, 5, 5}).count, 3, "the count");
    CHECK(mixedTrackKey(0) != 0, "key 0 counts in the hash");
}

void testSetMarks() {
    g_context = "set marks";
    SetMarks marks;
    CHECK_EQ(marks.of(refOf(1)), 0, "never changed");
    marks.changed(refOf(1));
    const uint64_t first = marks.of(refOf(1));
    CHECK(first != 0, "changed");
    marks.changed(refOf(2));
    CHECK_EQ(marks.of(refOf(1)), first, "another playlist's change leaves it");
    marks.changed(refOf(1));
    CHECK(marks.of(refOf(1)) > first, "changed again");
    CHECK(marks.of(refOf(1)) != marks.of(refOf(2)), "no two changes share a mark");
}

void testMade() {
    g_context = "a hold made";
    CHECK(showHoldOf(7, 4, 4, 99, 3).has_value(), "the count the router was given");
    CHECK(!showHoldOf(7, 3, 4, 99, 3), "a Browser with fewer: none");
    CHECK(!showHoldOf(7, 5, 4, 99, 3), "with more: none");
    CHECK(!showHoldOf(0, 4, 4, 99, 3), "no generation: none");
}

void testHeld() {
    g_context = "held";
    Browser browser;
    std::optional<ShowHold> hold = browser.show(7, kTracks);
    CHECK(hold.has_value(), "a Show leaves a hold");
    CHECK(browser.holds(*hold), "held");
    CHECK(browser.reads == "gm", "by the generation and the mark alone");
    browser.sort();
    CHECK(browser.holds(*hold), "after a sort");
    CHECK(browser.reads == "gm", "which makes no set mark");
    browser.marks.changed(refOf(2));
    CHECK(browser.holds(*hold), "another playlist's change");
    CHECK(browser.reads == "gm", "isn't the Browser's");
}

void testEnded() {
    g_context = "ended";
    Browser browser;
    std::optional<ShowHold> hold = browser.show(7, kTracks);
    browser.replace({11, 12, 13, 14, 15});
    CHECK(!browser.holds(*hold), "an insert");
    CHECK(browser.reads == "gmc", "told by the count");
    CHECK(!browser.holds(*hold), "asked again");
    CHECK(browser.reads == "gm", "the answer kept with its mark");
    browser.replace({11, 12, 13});
    CHECK(!browser.holds(*hold), "a removal");
    CHECK(browser.reads == "gmc", "told by the count");
    browser.replace({11, 12, 13, 99});
    CHECK(!browser.holds(*hold), "a list of the same length");
    CHECK(browser.reads == "gmch", "told by the hash");
    CHECK(!browser.holds(*hold), "asked again");
    CHECK(browser.reads == "gm", "hashed once a set change");

    std::optional<ShowHold> second = browser.show(8, kTracks);
    CHECK(!browser.holds(*hold), "another Show, though of the same tracks");
    CHECK(browser.reads == "g", "told by the generation");
    CHECK(browser.holds(*second), "which is held itself");
    browser.gen.reset();
    CHECK(!browser.holds(*second), "no Browser, or no origin");
    CHECK(browser.reads == "g", "nothing more read");
    ShowHold none;
    browser.gen = 0;
    CHECK(!browser.holds(none), "generation 0 never holds");
}

void testRestored() {
    g_context = "restored";
    Browser browser;
    std::optional<ShowHold> hold = browser.show(7, kTracks);
    browser.replace({21, 22, 23, 24});  // Cmd+Z to the Show before, of the same length
    CHECK(!browser.holds(*hold), "an undo to another list");
    browser.replace(kTracks);  // Cmd+Shift+Z
    CHECK(browser.holds(*hold), "a redo back");
    CHECK(browser.reads == "gmch", "by the hash");
    CHECK(browser.holds(*hold), "asked again");
    CHECK(browser.reads == "gm", "in constant time: the mark is renewed");
    browser.replace({11, 12, 13});
    browser.replace({14, 11, 12, 13});
    CHECK(browser.holds(*hold), "a track removed and put back elsewhere");
    CHECK(browser.reads == "gmch", "by one hash for both changes");
}

void testUnhashed() {
    g_context = "not hashed";
    Browser browser;
    std::optional<ShowHold> hold = browser.show(7, kTracks, false);
    CHECK(browser.holds(*hold), "held by the mark");
    browser.replace(kTracks);
    CHECK(!browser.holds(*hold), "a set change ends it, whatever the list");
    CHECK(browser.reads == "gm", "with nothing hashed");
}

}  // namespace

int main() {
    testTrackSet();
    testSetMarks();
    testMade();
    testHeld();
    testEnded();
    testRestored();
    testUnhashed();
    TEST_MAIN_END();
}
