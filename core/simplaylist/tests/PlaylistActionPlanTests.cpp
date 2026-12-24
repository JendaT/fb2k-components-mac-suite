//
//  PlaylistActionPlanTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for PlaylistActionPlan: the removal plan, locks, local drops,
//  queue replay and insertion points.
//
//  planRemoval is checked over every selection of up to 10 tracks, with and
//  without stale entries, against a simulation that takes the tracks out of a
//  list and finds the focused track by identity, not by counting. The
//  simulation follows the same rule, stale-last clamp included; a named case
//  documents that quirk. The other plans are tables. Pure C++, compiled
//  standalone; run by Scripts/build.sh.
//

#include "simplaylist/PlaylistActionPlan.h"
#include "TestHarness.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <set>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using jl::simplaylist::decideQueueReplay;
using jl::simplaylist::IndexRange;
using jl::simplaylist::InsertionPoint;
using jl::simplaylist::LocalDropAction;
using jl::simplaylist::LockFilter;
using jl::simplaylist::lockAllows;
using jl::simplaylist::planImportInsert;
using jl::simplaylist::planLocalDrop;
using jl::simplaylist::planRemoval;
using jl::simplaylist::QueueReplay;
using jl::simplaylist::RemovalPlan;
using jl::simplaylist::resolveInsertion;

namespace {

constexpr uint32_t kAdd = 1u << 0;
constexpr uint32_t kRemove = 1u << 1;
constexpr uint32_t kReorder = 1u << 2;
// The SDK's other filter bits: replace, rename, remove playlist, default action.
constexpr uint32_t kOtherBits = (1u << 3) | (1u << 4) | (1u << 5) | (1u << 6);

std::string describe(const std::vector<size_t> &v) {
    std::string s = "{";
    for (size_t i = 0; i < v.size(); i++) {
        if (i) s += ",";
        s += std::to_string(v[i]);
    }
    return s + "}";
}

std::string describeFocus(const std::optional<size_t> &focus) {
    return focus ? std::to_string(*focus) : std::string("none");
}

// =============================================================================
// planRemoval against a simulation
// =============================================================================

struct SimulatedRemoval {
    std::vector<size_t> remaining;  // the tracks left, by their position before the removal
    std::optional<size_t> focus;
};

// Takes the selected tracks out of 0..n-1 and finds where the track that takes
// focus is now. Which track that is follows the controller's rule: the one after
// the last selected entry, where the last is the largest entry (stale or not)
// clamped to the last track; if there is none, the one before the first
// selected entry; otherwise the first track.
SimulatedRemoval simulateRemoval(size_t n, const std::vector<size_t> &selection) {
    const std::set<size_t> selected(selection.begin(), selection.end());
    SimulatedRemoval out;
    for (size_t i = 0; i < n; i++) {
        if (!selected.count(i)) out.remaining.push_back(i);
    }
    if (out.remaining.size() == n || out.remaining.empty()) return out;  // nothing removed, or nothing left

    const size_t last = std::min(*selected.rbegin(), n - 1);
    const size_t first = *selected.begin();
    std::optional<size_t> focusedTrack;
    if (last + 1 < n) {
        focusedTrack = last + 1;
    } else if (first > 0) {
        focusedTrack = first - 1;
    }
    if (!focusedTrack) {
        out.focus = 0;
        return out;
    }
    auto it = std::find(out.remaining.begin(), out.remaining.end(), *focusedTrack);
    // The focused track is never a removed one; if it were, the simulation is wrong and no plan matches.
    out.focus = (it == out.remaining.end()) ? SIZE_MAX : (size_t)(it - out.remaining.begin());
    return out;
}

void checkRemovalImpl(size_t n, const std::vector<size_t> &selection, const char *file, int line) {
    g_checks++;
    const RemovalPlan plan = planRemoval(n, selection);
    const SimulatedRemoval want = simulateRemoval(n, selection);

    // The runs are in range, non-empty, ascending and apart (adjacent runs would be one).
    std::vector<char> removed(n, 0);
    size_t runTotal = 0;
    for (size_t r = 0; r < plan.runs.size(); r++) {
        const IndexRange &run = plan.runs[r];
        const bool apart = (r == 0) || run.begin > plan.runs[r - 1].end;
        if (run.begin >= run.end || run.end > n || !apart) {
            FAIL_AT(file, line, "n=%zu selection=%s: run %zu [%zu, %zu) is empty, out of range or not apart",
                    n, describe(selection).c_str(), r, run.begin, run.end);
            return;
        }
        for (size_t i = run.begin; i < run.end; i++) removed[i] = 1;
        runTotal += run.end - run.begin;
    }
    std::vector<size_t> remaining;
    for (size_t i = 0; i < n; i++) {
        if (!removed[i]) remaining.push_back(i);
    }

    if (remaining != want.remaining || plan.removed != runTotal || plan.removed != n - want.remaining.size() ||
        plan.focus != want.focus) {
        FAIL_AT(file, line,
                "n=%zu selection=%s:\n  got  remaining %s removed %zu (runs hold %zu) focus %s\n"
                "  want remaining %s removed %zu focus %s",
                n, describe(selection).c_str(), describe(remaining).c_str(), plan.removed, runTotal,
                describeFocus(plan.focus).c_str(), describe(want.remaining).c_str(), n - want.remaining.size(),
                describeFocus(want.focus).c_str());
    }
}
// Variadic: brace-initialised lists as arguments contain bare commas.
#define checkRemoval(...) checkRemovalImpl(__VA_ARGS__, __FILE__, __LINE__)

void testRemovalExhaustive() {
    g_context = "planRemoval: every selection up to 10 tracks";
    size_t cases = 0;
    for (size_t n = 0; n <= 10; n++) {
        // Stale entries: at the end, past it, and several, the way a selection
        // made before tracks went can hold them.
        const std::vector<std::vector<size_t>> staleSets = {{}, {n}, {n + 7}, {n, n + 1, 64}};
        for (uint32_t bits = 0; bits < (1u << n); bits++) {
            std::vector<size_t> inRange;
            for (size_t i = 0; i < n; i++) {
                if (bits & (1u << i)) inRange.push_back(i);
            }
            for (const auto &stale : staleSets) {
                std::vector<size_t> selection = inRange;
                selection.insert(selection.end(), stale.begin(), stale.end());
                checkRemoval(n, selection);
                cases++;
            }
        }
    }
    CHECK_EQ(cases, 2047 * 4, "every subset of 0..n-1 for n = 0..10, with each stale set");
}

void checkPlanImpl(size_t n, const std::vector<size_t> &selection, size_t wantRemoved,
                   const std::vector<IndexRange> &wantRuns, std::optional<size_t> wantFocus, const char *what,
                   const char *file, int line) {
    g_checks++;
    const RemovalPlan plan = planRemoval(n, selection);
    bool runsEqual = plan.runs.size() == wantRuns.size();
    for (size_t r = 0; runsEqual && r < wantRuns.size(); r++) {
        runsEqual = plan.runs[r].begin == wantRuns[r].begin && plan.runs[r].end == wantRuns[r].end;
    }
    if (plan.removed != wantRemoved || !runsEqual || plan.focus != wantFocus) {
        std::string gotRuns;
        for (const IndexRange &run : plan.runs) gotRuns += "[" + std::to_string(run.begin) + "," + std::to_string(run.end) + ")";
        FAIL_AT(file, line, "%s: n=%zu selection=%s: got removed %zu runs %s focus %s, want removed %zu focus %s",
                what, n, describe(selection).c_str(), plan.removed, gotRuns.c_str(),
                describeFocus(plan.focus).c_str(), wantRemoved, describeFocus(wantFocus).c_str());
    }
    checkRemovalImpl(n, selection, file, line);  // and the simulation agrees
}
#define checkPlan(...) checkPlanImpl(__VA_ARGS__, __FILE__, __LINE__)

void testRemovalNamedCases() {
    g_context = "planRemoval: named cases";
    const std::optional<size_t> none;

    // The quirk, kept: the stale 50 counts as the last selected entry, clamped to
    // track 9, so nothing is "after" it and focus goes before the first selected.
    checkPlan(10, {2, 50}, 1, {{2, 3}}, size_t(1), "stale-selection quirk: {2, 50} of 10 focuses 1");
    checkPlan(10, {2}, 1, {{2, 3}}, size_t(2), "the same removal without the stale entry focuses 2");

    checkPlan(10, {3, 4, 5}, 3, {{3, 6}}, size_t(3), "a block: the track after it takes its place");
    checkPlan(10, {1, 4, 6}, 3, {{1, 2}, {4, 5}, {6, 7}}, size_t(4), "scattered: track 7 is now at 4");
    checkPlan(10, {9}, 1, {{9, 10}}, size_t(8), "nothing after the last: the track before");
    checkPlan(10, {7, 8, 9}, 3, {{7, 10}}, size_t(6), "a block at the end: the track before it");
    checkPlan(10, {0, 9}, 2, {{0, 1}, {9, 10}}, size_t(0), "first and last: nothing after, nothing before, first");
    checkPlan(10, {0, 1, 2}, 3, {{0, 3}}, size_t(0), "a block at the start: the track after it, now first");
    checkPlan(10, {0, 1, 2, 3, 4, 5, 6, 7, 8, 9}, 10, {{0, 10}}, none, "everything removed: no focus");
    checkPlan(10, {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 12}, 10, {{0, 10}}, none, "everything plus a stale entry: no focus");
    checkPlan(10, {10, 20}, 0, {}, none, "only stale entries: nothing removed, no focus");
    checkPlan(10, {}, 0, {}, none, "empty selection: nothing removed");
    checkPlan(0, {0}, 0, {}, none, "an empty playlist: nothing removed");
    checkPlan(1, {0}, 1, {{0, 1}}, none, "the only track: no focus");
    checkPlan(10, {6, 1, 4, 4}, 3, {{1, 2}, {4, 5}, {6, 7}}, size_t(4), "read as a set: order and repeats don't matter");

    // A large list, every other track selected: the last selected is 49,998, and
    // 24,999 tracks before it go, so the track after it lands at 24,999.
    std::vector<size_t> everyOther;
    for (size_t i = 0; i < 50000; i += 2) everyOther.push_back(i);
    const RemovalPlan big = planRemoval(50000, everyOther);
    CHECK_EQ(big.removed, 25000, "50,000 tracks, every other: removed");
    CHECK_EQ(big.runs.size(), 25000, "50,000 tracks, every other: one run each");
    CHECK(big.focus.has_value(), "50,000 tracks, every other: has focus");
    CHECK_EQ(big.focus.value_or(SIZE_MAX), 24999, "50,000 tracks, every other: focus");
    checkRemoval(50000, everyOther);
}

// =============================================================================
// Locks
// =============================================================================

void testLocks() {
    g_context = "lockAllows";
    // The SDK's playlist_lock::filter_add, filter_remove and filter_reorder.
    CHECK_EQ(static_cast<uint32_t>(LockFilter::Add), 1, "Add is bit 0");
    CHECK_EQ(static_cast<uint32_t>(LockFilter::Remove), 2, "Remove is bit 1");
    CHECK_EQ(static_cast<uint32_t>(LockFilter::Reorder), 4, "Reorder is bit 2");

    struct Row {
        uint32_t mask;
        bool add, remove, reorder;
        const char *what;
    };
    const Row rows[] = {
        {0, true, true, true, "no lock"},
        {kAdd, false, true, true, "add lock"},
        {kRemove, true, false, true, "remove lock"},
        {kReorder, true, true, false, "reorder lock"},
        {kAdd | kRemove, false, false, true, "add and remove"},
        {kAdd | kReorder, false, true, false, "add and reorder"},
        {kRemove | kReorder, true, false, false, "remove and reorder"},
        {kAdd | kRemove | kReorder, false, false, false, "add, remove and reorder (an autoplaylist)"},
        {kOtherBits, true, true, true, "only the other bits: replace, rename, remove playlist, default action"},
        {kOtherBits | kRemove, true, false, true, "the other bits and remove"},
        {0xFFFFFFFFu, false, false, false, "every bit"},
    };
    for (const Row &row : rows) {
        CHECK_EQ(lockAllows(row.mask, LockFilter::Add), row.add, row.what);
        CHECK_EQ(lockAllows(row.mask, LockFilter::Remove), row.remove, row.what);
        CHECK_EQ(lockAllows(row.mask, LockFilter::Reorder), row.reorder, row.what);
    }
}

// =============================================================================
// Local drops
// =============================================================================

void testLocalDrop() {
    g_context = "planLocalDrop";
    struct Row {
        bool wantsMove;
        bool samePlaylist;
        uint32_t destMask;
        LocalDropAction expected;
        const char *what;
    };
    const Row rows[] = {
        {false, true, 0, LocalDropAction::Insert, "copy inside the playlist"},
        {false, true, kReorder, LocalDropAction::Insert, "a copy is not a reorder: the reorder lock doesn't stop it"},
        {false, true, kAdd, LocalDropAction::Insert, "copy, add lock: the insert refuses it later"},
        {false, false, 0, LocalDropAction::Insert, "copy from another playlist"},
        {false, false, kAdd | kRemove | kReorder, LocalDropAction::Insert, "copy from another playlist, all locked"},

        {true, true, 0, LocalDropAction::Reorder, "Move inside the playlist"},
        {true, true, kReorder, LocalDropAction::Nothing, "D36: a reorder-locked Move inside the playlist does nothing"},
        {true, true, kAdd | kRemove | kReorder, LocalDropAction::Nothing, "D36: all locked, nothing, not a fallback copy"},
        {true, true, kAdd, LocalDropAction::Reorder, "Move inside, add lock: a reorder adds nothing"},
        {true, true, kRemove, LocalDropAction::Reorder, "Move inside, remove lock: a reorder removes nothing"},
        {true, true, kOtherBits, LocalDropAction::Reorder, "Move inside, only the other bits"},

        {true, false, 0, LocalDropAction::InsertThenRemove, "Move from another playlist"},
        {true, false, kReorder, LocalDropAction::InsertThenRemove, "Move from another, destination reorder-locked"},
        {true, false, kAdd, LocalDropAction::InsertThenRemove, "Move from another, add lock: the insert refuses it later"},
    };
    for (const Row &row : rows) {
        CHECK_EQ((int)planLocalDrop(row.wantsMove, row.samePlaylist, row.destMask, false, false), (int)row.expected, row.what);
    }

    // S43, K1: the same table with the source, the destination or both the Browser. Only a Move from another playlist
    // changes, to a copy.
    g_context = "planLocalDrop, protected";
    for (const Row &row : rows) {
        for (int which = 1; which < 4; which++) {
            const bool source = which & 1, destination = which & 2;
            if (row.samePlaylist && source != destination) continue;  // one playlist is protected or it isn't
            const LocalDropAction expected =
                row.expected == LocalDropAction::InsertThenRemove ? LocalDropAction::Insert : row.expected;
            CHECK_EQ((int)planLocalDrop(row.wantsMove, row.samePlaylist, row.destMask, source, destination), (int)expected,
                     row.what);
        }
    }
    CHECK_EQ((int)planLocalDrop(true, true, 0, true, true), (int)LocalDropAction::Reorder,
             "a Move inside the Browser is still a reorder");
}

// =============================================================================
// Queue replay
// =============================================================================

void testQueueReplay() {
    g_context = "decideQueueReplay";
    struct Row {
        bool playlistValid, itemValid, sameTrack;
        QueueReplay expected;
        const char *what;
    };
    const Row rows[] = {
        {true, true, true, QueueReplay::AtSavedPlace, "the same track at the saved place"},
        {true, true, false, QueueReplay::ByTrack, "another track there now"},
        {true, false, true, QueueReplay::ByTrack, "the item is past the playlist's end"},
        {true, false, false, QueueReplay::ByTrack, "past the end, no track read"},
        {false, true, true, QueueReplay::ByTrack, "the playlist is gone or was never set"},
        {false, true, false, QueueReplay::ByTrack, "no playlist, no track"},
        {false, false, true, QueueReplay::ByTrack, "no playlist, no item"},
        {false, false, false, QueueReplay::ByTrack, "nothing valid"},
    };
    for (const Row &row : rows) {
        CHECK_EQ((int)decideQueueReplay(row.playlistValid, row.itemValid, row.sameTrack), (int)row.expected, row.what);
    }
}

// =============================================================================
// Insertion points
// =============================================================================

void testInsertion() {
    g_context = "resolveInsertion";
    struct Row {
        InsertionPoint at;
        size_t countNow;
        size_t expected;
        const char *what;
    };
    const Row rows[] = {
        {std::nullopt, 0, 0, "append to an empty list"},
        {std::nullopt, 10, 10, "append"},
        {std::nullopt, 15, 15, "append goes to the end as it is at the write"},
        {size_t(0), 10, 0, "before the first track"},
        {size_t(5), 10, 5, "in the middle"},
        {size_t(9), 10, 9, "before the last track"},
        {size_t(10), 10, 10, "at the end"},
        {size_t(11), 10, 10, "past the end: the end"},
        {size_t(12), 8, 8, "tracks went before the write: the end"},
        {size_t(3), 0, 0, "the list emptied: the end"},
        {size_t(SIZE_MAX), 10, 10, "the old append value: the end"},
    };
    for (const Row &row : rows) {
        CHECK_EQ(resolveInsertion(row.at, row.countNow), row.expected, row.what);
    }

    g_context = "planImportInsert";
    struct ImportRow {
        InsertionPoint at;
        size_t countNow;
        uint32_t lockMask;
        std::optional<size_t> expected;
        const char *what;
    };
    const ImportRow importRows[] = {
        {std::nullopt, 10, 0, size_t(10), "append, no lock"},
        {std::nullopt, 25, 0, size_t(25), "append stays append when tracks came while it read"},
        {size_t(4), 10, 0, size_t(4), "a position inside the list"},
        {size_t(12), 8, 0, size_t(8), "a position past the end by completion: the end"},
        {size_t(8), 8, 0, size_t(8), "a position at the end: the end"},
        {size_t(3), 0, 0, size_t(0), "the list emptied while it read: the end, which is 0"},
        {std::nullopt, 0, 0, size_t(0), "append to an empty list"},
        {size_t(4), 10, kAdd, std::nullopt, "add lock at completion: refused"},
        {std::nullopt, 10, kAdd, std::nullopt, "add lock, append: refused"},
        {size_t(4), 10, kRemove | kReorder, size_t(4), "remove and reorder locks don't stop an add"},
        {size_t(4), 10, kOtherBits, size_t(4), "the other bits don't stop an add"},
        {size_t(4), 10, kAdd | kRemove | kReorder, std::nullopt, "an autoplaylist: refused"},
    };
    for (const ImportRow &row : importRows) {
        const std::optional<size_t> got = planImportInsert(row.at, row.countNow, row.lockMask);
        CHECK_EQ(got.has_value(), row.expected.has_value(), row.what);
        if (got && row.expected) CHECK_EQ(*got, *row.expected, row.what);
    }
}

}  // namespace

int main() {
    testRemovalExhaustive();
    testRemovalNamedCases();
    testLocks();
    testLocalDrop();
    testQueueReplay();
    testInsertion();

    TEST_MAIN_END();
}
