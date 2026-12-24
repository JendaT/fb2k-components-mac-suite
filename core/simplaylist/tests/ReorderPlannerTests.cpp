//
//  ReorderPlannerTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for ReorderPlanner (drag-reorder permutation) and DragSourceCheck
//  (the check that guards a Move).
//
//  Ground truth is a naive simulation: remove the source items from the list,
//  then insert them (in original order) at the adjusted destination. The
//  planner's permutation applied to the identity list must equal it.
//  Pure C++, compiled standalone; run as a gating phase by Scripts/build.sh.
//

#include "simplaylist/ReorderPlanner.h"
#include "simplaylist/DragSourceCheck.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <set>
#include <string>
#include <vector>

using namespace jl::simplaylist;

// Naive ground truth: literally remove then insert. The insert position is
// derived independently of adjustedReorderDestination (the function under
// test): "insert before original index destIndex" means the moved block goes
// after every remaining item whose original index is below destIndex.
static std::vector<size_t> simulateMove(size_t itemCount,
                                        const std::vector<size_t> &sortedSources,
                                        size_t destIndex) {
    std::set<size_t> sourceSet(sortedSources.begin(), sortedSources.end());
    std::vector<size_t> remaining;
    for (size_t i = 0; i < itemCount; i++) {
        if (!sourceSet.count(i)) remaining.push_back(i);
    }
    size_t insertPos = 0;
    for (size_t v : remaining) {
        if (v < destIndex) insertPos++;
    }
    std::vector<size_t> result(remaining.begin(), remaining.begin() + insertPos);
    result.insert(result.end(), sortedSources.begin(), sortedSources.end());
    result.insert(result.end(), remaining.begin() + insertPos, remaining.end());
    return result;
}

static std::string describe(const std::vector<size_t> &v) {
    std::string s = "[";
    for (size_t i = 0; i < v.size(); i++) {
        if (i) s += ",";
        s += std::to_string(v[i]);
    }
    return s + "]";
}

static void checkCaseImpl(size_t itemCount, const std::vector<size_t> &sources,
                          size_t dest, const char *name, const char *file, int line) {
    g_checks++;
    std::vector<size_t> got = jl::simplaylist::planReorder(itemCount, sources, dest);
    std::vector<size_t> want = simulateMove(itemCount, sources, dest);
    if (got != want) {
        FAIL_AT(file, line, "%s: N=%zu sources=%s dest=%zu:\n  got  %s\n  want %s",
                name, itemCount, describe(sources).c_str(), dest,
                describe(got).c_str(), describe(want).c_str());
        return;
    }
    // Sanity: result is a permutation of 0..N-1
    g_checks++;
    std::vector<size_t> sorted = got;
    std::sort(sorted.begin(), sorted.end());
    for (size_t i = 0; i < sorted.size(); i++) {
        if (sorted[i] != i) {
            FAIL_AT(file, line, "%s: result is not a permutation: %s", name, describe(got).c_str());
            return;
        }
    }
}
// Variadic: brace-initialised lists as arguments contain bare commas.
#define checkCase(...) checkCaseImpl(__VA_ARGS__, __FILE__, __LINE__)

// Direct unit check on adjustedReorderDestination with a hand-computed
// expectation (not derived from the implementation).
static void checkAdjustedDestImpl(const std::vector<size_t> &sources, size_t dest,
                                  size_t want, const char *name, const char *file, int line) {
    g_checks++;
    size_t got = jl::simplaylist::adjustedReorderDestination(sources, dest);
    if (got != want) {
        FAIL_AT(file, line, "%s: adjustedReorderDestination(%s, %zu): got %zu want %zu",
                name, describe(sources).c_str(), dest, got, want);
    }
}
#define checkAdjustedDest(...) checkAdjustedDestImpl(__VA_ARGS__, __FILE__, __LINE__)

// Hostile/degenerate input: planReorder must sanitize (dedupe, drop
// out-of-range) and produce the same plan as the clean equivalent, never
// running past the end of the order array.
static void checkHostileCaseImpl(size_t itemCount, const std::vector<size_t> &rawSources,
                                 size_t dest, const char *name, const char *file, int line) {
    std::set<size_t> sanitized;
    for (size_t s : rawSources) {
        if (s < itemCount) sanitized.insert(s);
    }
    std::vector<size_t> clean(sanitized.begin(), sanitized.end());
    g_checks++;
    std::vector<size_t> got = jl::simplaylist::planReorder(itemCount, rawSources, dest);
    std::vector<size_t> want = simulateMove(itemCount, clean, dest);
    if (got != want) {
        FAIL_AT(file, line, "%s: N=%zu raw=%s dest=%zu:\n  got  %s\n  want %s",
                name, itemCount, describe(rawSources).c_str(), dest,
                describe(got).c_str(), describe(want).c_str());
    }
}
#define checkHostileCase(...) checkHostileCaseImpl(__VA_ARGS__, __FILE__, __LINE__)

// Deterministic PRNG so failures are reproducible.
static uint64_t g_rng = 0xC0FFEE;
static uint64_t nextRand() {
    g_rng ^= g_rng << 13;
    g_rng ^= g_rng >> 7;
    g_rng ^= g_rng << 17;
    return g_rng;
}

// Naive ground truth for planReverse: pull the items at the (sanitised)
// positions out, reverse that list, and write it back into the same slots.
static std::vector<size_t> simulateReverse(size_t itemCount, std::vector<size_t> positions) {
    std::set<size_t> uniq;
    for (size_t p : positions) if (p < itemCount) uniq.insert(p);
    std::vector<size_t> slots(uniq.begin(), uniq.end());
    std::vector<size_t> list(itemCount);
    for (size_t i = 0; i < itemCount; i++) list[i] = i;
    std::vector<size_t> picked;
    for (size_t s : slots) picked.push_back(list[s]);
    std::reverse(picked.begin(), picked.end());
    for (size_t k = 0; k < slots.size(); k++) list[slots[k]] = picked[k];
    return list;
}

static void checkReverseImpl(size_t n, const std::vector<size_t> &positions, const char *what,
                             const char *file, int line) {
    std::vector<size_t> got = jl::simplaylist::planReverse(n, positions);
    std::vector<size_t> want = simulateReverse(n, positions);
    g_checks++;
    if (got != want) {
        FAIL_AT(file, line, "%s (n=%zu, %zu positions)", what, n, positions.size());
    }
    // Always a valid permutation of 0..n-1, whatever the input.
    std::vector<size_t> sorted = got;
    std::sort(sorted.begin(), sorted.end());
    bool perm = sorted.size() == n;
    for (size_t i = 0; perm && i < n; i++) perm = (sorted[i] == i);
    CHECK(perm, "reverse yields a permutation");
}
#define checkReverse(...) checkReverseImpl(__VA_ARGS__, __FILE__, __LINE__)

// --- allStillInPlace, and the drop logic it guards ---
//
// allStillInPlace and planReorder below are the real code. The model around them
// is not: the drop branches live in PlaylistCommands, and these are copies of
// their logic. They show the reasoning holds; Tests/PlaylistCommandsTests.mm
// holds the real branches to it against the fake host.

// Position -> track identity. The real sameAt compares metadb handles. Indexing
// is unchecked on purpose: a sameAt call with an out-of-range position trips ASan.
using ModelItems = std::vector<int>;

static bool stillInPlace(const ModelItems &playlist, const std::vector<size_t> &positions,
                         const ModelItems &captured) {
    return jl::simplaylist::allStillInPlace(positions, playlist.size(), [&](size_t k, size_t position) {
        return playlist[position] == captured[k];
    });
}

static ModelItems insertedAt(ModelItems items, size_t at, const ModelItems &captured) {
    items.insert(items.begin() + (int64_t)std::min(at, items.size()), captured.begin(), captured.end());
    return items;
}

// Same-playlist drop. Move reorders only if the captured items are still in place,
// otherwise it falls back to the copy. Option-copy never consults the check.
static ModelItems modelSamePlaylistDrop(const ModelItems &atDrop, const std::vector<size_t> &positions,
                                        const ModelItems &captured, bool isMove, size_t insertAt) {
    if (isMove && stillInPlace(atDrop, positions, captured)) {
        ModelItems out;
        for (size_t old : jl::simplaylist::planReorder(atDrop.size(), positions, insertAt)) {
            out.push_back(atDrop[old]);
        }
        return out;
    }
    return insertedAt(atDrop, insertAt, captured);
}

struct ModelPlaylist {
    int guid;
    ModelItems items;
};

static size_t modelFindByGuid(const std::vector<ModelPlaylist> &playlists, int guid) {
    for (size_t i = 0; i < playlists.size(); i++) {
        if (playlists[i].guid == guid) return i;
    }
    return SIZE_MAX;
}

// Cross-playlist Move: insert, then remove only from the GUID-resolved source and
// only if the captured items are still in place. Returns whether it removed.
static bool modelMoveAcross(std::vector<ModelPlaylist> &playlists, int sourceGuid, size_t dest,
                            const std::vector<size_t> &positions, const ModelItems &captured) {
    playlists[dest].items = insertedAt(playlists[dest].items, playlists[dest].items.size(), captured);
    size_t source = modelFindByGuid(playlists, sourceGuid);
    if (source == SIZE_MAX || source == dest) return false;
    ModelItems &from = playlists[source].items;
    if (!stillInPlace(from, positions, captured)) return false;
    for (size_t i = positions.size(); i-- > 0;) {
        from.erase(from.begin() + (int64_t)positions[i]);
    }
    return true;
}

static void testAllStillInPlace() {
    g_context = "allStillInPlace";
    CHECK(stillInPlace({10, 20, 30}, {0, 2}, {10, 30}), "all match");
    CHECK(stillInPlace({10, 20, 30}, {1}, {20}), "single match");
    CHECK(!stillInPlace({10, 20, 30}, {0, 2}, {10, 99}), "last one mismatches");
    CHECK(!stillInPlace({10, 20, 30}, {0, 2}, {99, 30}), "first one mismatches");
    CHECK(!stillInPlace({10, 20, 30}, {1, 3}, {20, 40}), "one position out of range");
    CHECK(!stillInPlace({10, 20, 30}, {3}, {40}), "position equal to the count is out of range");
    CHECK(!stillInPlace({}, {0}, {10}), "empty playlist");
    CHECK(!stillInPlace({10, 20, 30}, {}, {}), "nothing captured is not a match");
    CHECK(!stillInPlace({}, {}, {}), "nothing captured, empty playlist");

    // sameAt gets each position's place in the list, in order, and nothing after
    // the first failure.
    std::vector<size_t> seenK, seenPosition;
    bool result = jl::simplaylist::allStillInPlace(std::vector<size_t>{2, 5, 7}, 10, [&](size_t k, size_t position) {
        seenK.push_back(k);
        seenPosition.push_back(position);
        return position != 5;
    });
    CHECK(!result, "stops on the mismatch");
    CHECK((seenK == std::vector<size_t>{0, 1}), "sameAt gets the place in the list");
    CHECK((seenPosition == std::vector<size_t>{2, 5}), "sameAt gets the position, nothing after the mismatch");
}

// Tracks 20 and 40 captured at positions 1 and 3, then the source is edited during
// the drag. Row order: edits that leave them in place, then edits that don't.
static void testSourceEditedDuringDrag() {
    g_context = "source edited during the drag";
    const std::vector<size_t> positions = {1, 3};
    const ModelItems captured = {20, 40};
    const size_t insertAt = 2;

    const struct {
        const char *name;
        ModelItems atDrop;
        bool inPlace;
    } edits[] = {
        {"no edit", {10, 20, 30, 40, 50}, true},
        {"track appended", {10, 20, 30, 40, 50, 60}, true},
        {"tail removed", {10, 20, 30, 40}, true},
        {"track between them replaced", {10, 20, 99, 40, 50}, true},
        {"track inserted above", {5, 10, 20, 30, 40, 50}, false},
        {"track removed above", {20, 30, 40, 50}, false},
        {"a captured track removed", {10, 30, 40, 50}, false},
        {"captured tracks swapped", {10, 40, 30, 20, 50}, false},
        {"playlist sorted descending", {50, 40, 30, 20, 10}, false},
        {"cut short of the last position", {10, 20}, false},
        {"emptied", {}, false},
    };

    for (const auto &edit : edits) {
        CHECK(stillInPlace(edit.atDrop, positions, captured) == edit.inPlace, edit.name);

        // Option-copy inserts the captured tracks and touches nothing else, even
        // when the original indices now name other tracks.
        ModelItems copied = modelSamePlaylistDrop(edit.atDrop, positions, captured, false, insertAt);
        CHECK(copied == insertedAt(edit.atDrop, insertAt, captured), edit.name);

        ModelItems moved = modelSamePlaylistDrop(edit.atDrop, positions, captured, true, insertAt);
        if (edit.inPlace) {
            // A reorder: the same tracks, the captured block at its new place.
            ModelItems sortedMoved = moved, sortedAtDrop = edit.atDrop;
            std::sort(sortedMoved.begin(), sortedMoved.end());
            std::sort(sortedAtDrop.begin(), sortedAtDrop.end());
            CHECK(sortedMoved == sortedAtDrop, edit.name);
            size_t block = jl::simplaylist::adjustedReorderDestination(positions, insertAt);
            CHECK(moved[block] == 20 && moved[block + 1] == 40, edit.name);
        } else {
            // Falls back to the copy: nothing lost, nothing reordered.
            CHECK(moved == copied, edit.name);
        }
    }

    // Old behaviour, pinned: reading the original indices after an insert above
    // gives the wrong tracks. This is why Option-copy uses the captured ones.
    const ModelItems shifted = {5, 10, 20, 30, 40, 50};
    CHECK(shifted[positions[0]] == 10 && shifted[positions[1]] == 30,
          "the original indices now name other tracks");

    // Identical tracks can't be told apart. Harmless: acting on either gives the
    // same list. The move still goes ahead.
    CHECK(stillInPlace({7, 7, 7}, {0, 1}, {7, 7}), "identical tracks after a removal still match");
}

// D18: drag from A, then reorder the playlists during the drag. B holds the same
// tracks, so a handle check at A's old index passes against the wrong playlist.
static void testReorderedPlaylistsWithIdenticalTracks() {
    g_context = "D18 reordered playlists";
    const int guidA = 100, guidB = 200, guidC = 300;
    const ModelItems tracks = {1, 2, 3};
    const std::vector<size_t> positions = {1};
    const ModelItems captured = {2};
    const size_t rawSourceIndex = 0;  // A's index at drag start

    {
        // Order is now B, A, C. Move to C.
        std::vector<ModelPlaylist> playlists = {{guidB, tracks}, {guidA, tracks}, {guidC, {}}};
        CHECK(stillInPlace(playlists[rawSourceIndex].items, positions, captured),
              "the handle check alone passes on the wrong playlist");
        CHECK_EQ(modelFindByGuid(playlists, guidA), 1, "the GUID finds A at its new index");
        CHECK(modelMoveAcross(playlists, guidA, 2, positions, captured), "the move removes");
        CHECK((playlists[1].items == ModelItems{1, 3}), "removed from A");
        CHECK((playlists[0].items == tracks), "B untouched");
        CHECK((playlists[2].items == captured), "inserted into C");
    }
    {
        // Same order, Move onto B, now at A's old index. By raw index that looks
        // like a same-playlist reorder of B. By GUID it is a move from A to B.
        std::vector<ModelPlaylist> playlists = {{guidB, tracks}, {guidA, tracks}};
        const size_t dest = 0;
        CHECK_EQ(rawSourceIndex, dest, "the raw index says same playlist");
        CHECK(modelFindByGuid(playlists, guidA) != dest, "the GUID says otherwise");
        CHECK(modelMoveAcross(playlists, guidA, dest, positions, captured), "the move removes");
        CHECK((playlists[1].items == ModelItems{1, 3}), "removed from A");
        CHECK((playlists[0].items == ModelItems{1, 2, 3, 2}), "added to B");
    }
    {
        // A deleted during the drag; B has moved to its index. Copy only.
        std::vector<ModelPlaylist> playlists = {{guidB, tracks}, {guidC, {}}};
        CHECK_EQ(modelFindByGuid(playlists, guidA), SIZE_MAX, "source gone");
        CHECK(!modelMoveAcross(playlists, guidA, 1, positions, captured), "nothing removed");
        CHECK((playlists[0].items == tracks), "B untouched");
        CHECK((playlists[1].items == captured), "C still gets the copy");
    }
    {
        // A edited during the drag. Copy only, however the playlists are ordered.
        std::vector<ModelPlaylist> playlists = {{guidB, tracks}, {guidA, {9, 1, 2, 3}}, {guidC, {}}};
        CHECK(!modelMoveAcross(playlists, guidA, 2, positions, captured), "nothing removed");
        CHECK((playlists[1].items == ModelItems{9, 1, 2, 3}), "A untouched");
        CHECK((playlists[0].items == tracks), "B untouched");
        CHECK((playlists[2].items == captured), "C still gets the copy");
    }
}

int main() {
    // Hand-built edge cases
    checkCase(5, {1}, 4, "single forward");
    checkCase(5, {3}, 0, "single backward");
    checkCase(5, {1}, 1, "no-op same place");
    checkCase(5, {1}, 2, "insert right after self");
    checkCase(6, {1, 3, 5}, 0, "scattered to front");
    checkCase(6, {0, 1, 2}, 6, "block to end");
    checkCase(6, {0, 5}, 3, "ends to middle");
    checkCase(4, {0, 1, 2, 3}, 2, "move everything");
    checkCase(1, {0}, 1, "one item to end");
    checkCase(5, {}, 3, "empty sources = identity");
    checkCase(5, {2}, 5, "dest at end (itemCount)");
    checkCase(7, {2, 3}, 3, "dest inside the moved block");

    // adjustedReorderDestination directly: dest minus distinct sources below it
    checkAdjustedDest({}, 5, 5, "no sources");
    checkAdjustedDest({0}, 5, 4, "one below");
    checkAdjustedDest({1, 2}, 2, 1, "one of two below");
    checkAdjustedDest({3, 4}, 2, 2, "none below");
    checkAdjustedDest({0, 1, 2}, 3, 0, "all below");
    checkAdjustedDest({2}, 0, 0, "dest zero");
    checkAdjustedDest({1, 1, 1}, 3, 2, "duplicates counted once");
    checkAdjustedDest({0, 0, 0}, 1, 0, "duplicates must not underflow");

    // Hostile/degenerate planReorder inputs (heap-overflow guard coverage):
    // duplicates, out-of-range sources, dest far past the end
    checkHostileCase(5, {2, 2, 3}, 4, "duplicate sources");
    checkHostileCase(5, {7, 8}, 2, "all sources out of range");
    checkHostileCase(5, {1, 100, 1}, 9, "mixed junk, huge dest");
    checkHostileCase(3, {0, 1, 2, 0, 1, 2}, 1, "everything duplicated");
    checkHostileCase(4, {3, 3}, 100, "dup at tail, dest past end");

    // Randomized sweep: every subset size, dest across full range incl. end
    for (int iter = 0; iter < 2000; iter++) {
        size_t n = 1 + nextRand() % 30;
        std::vector<size_t> sources;
        for (size_t i = 0; i < n; i++) {
            if (nextRand() % 3 == 0) sources.push_back(i);
        }
        size_t dest = nextRand() % (n + 1);  // 0..n inclusive (n = end)
        checkCase(n, sources, dest, "random");
    }

    // --- planReverse ---
    g_context = "reverse";
    {
        std::vector<size_t> all = {0, 1, 2, 3, 4};
        std::vector<size_t> got = jl::simplaylist::planReverse(5, all);
        CHECK((got == std::vector<size_t>{4, 3, 2, 1, 0}), "whole list reversed");
        CHECK((jl::simplaylist::planReverse(5, {}) == std::vector<size_t>{0, 1, 2, 3, 4}),
              "no positions is the identity");
        CHECK((jl::simplaylist::planReverse(5, {1, 3}) == std::vector<size_t>{0, 3, 2, 1, 4}),
              "only the selected slots swap; the item between them stays");
        CHECK((jl::simplaylist::planReverse(5, {2}) == std::vector<size_t>{0, 1, 2, 3, 4}),
              "a single selected item stays put");
        CHECK(jl::simplaylist::planReverse(0, {}).empty(), "empty playlist");
        // Reversal is its own inverse: applying the permutation twice restores order.
        std::vector<size_t> once = jl::simplaylist::planReverse(6, {0, 2, 3, 5});
        std::vector<size_t> twice(6);
        for (size_t i = 0; i < 6; i++) twice[i] = once[once[i]];
        CHECK((twice == std::vector<size_t>{0, 1, 2, 3, 4, 5}), "reverse twice is the identity");
    }
    // Hostile input: unsorted, duplicated and out-of-range positions (a stale selection).
    checkReverse(5, {3, 1}, "unsorted");
    checkReverse(5, {1, 1, 3}, "duplicate");
    checkReverse(5, {1, 9, 3}, "out of range ignored");
    checkReverse(3, {7, 8}, "all out of range");
    for (int iter = 0; iter < 2000; iter++) {
        size_t n = nextRand() % 30;
        std::vector<size_t> positions;
        for (size_t i = 0; i < n + 3; i++) {
            if (nextRand() % 3 == 0) positions.push_back(nextRand() % (n + 3));
        }
        checkReverse(n, positions, "random");
    }

    testAllStillInPlace();
    testSourceEditedDuringDrag();
    testReorderedPlaylistsWithIdenticalTracks();

    TEST_MAIN_END();
}
