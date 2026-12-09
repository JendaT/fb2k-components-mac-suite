//
//  PlaylistChangeFlushTests.mm
//  foo_simplaylist_mac
//
//  The flush's hop and what one flush holds: one hop per burst, a take before the hop leaving the hop
//  nothing, a burst of one-by-one notes as one edit, metadb notes counted beside the playlist's, and
//  the bound callback's notes (D207) counted apart, with a delta of their own; and the marks a flush
//  makes (flushMarkCounts: h_* for the panels' own callback's notes, b_edits for the bound one's).
//  Then the helpers the callbacks turn the host's masks and orders with, against a plain walk. The
//  order the panels see it in is the viewport tables' (Tests/PlaylistViewportSessionTests.mm, q and
//  r, and the bound ones).
//
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

// TEST_DEPS: src/Core/PlaylistDelta.mm src/Core/DetectionCore.mm src/Core/GroupLayout.mm

#import <Foundation/Foundation.h>
#include "../src/Core/PlaylistChangeFlush.h"
#import "TestHarness.h"

#include <functional>
#include <optional>
#include <random>
#include <vector>

using namespace simplaylist;

namespace {

const PlaylistRef kList = *PlaylistRef::parse("00000000-0000-0000-0000-000000000001");
const PlaylistRef kOtherList = *PlaylistRef::parse("00000000-0000-0000-0000-000000000002");

// The hop as a count, run when the test says it arrives.
struct Hops {
    int armed = 0;
    PlaylistChangeFlush flush{[this] { armed++; }};

    // What the real hop does: hopArrived, then take what's waiting and hand it on.
    int arrive(std::vector<PlaylistChangesPtr> &delivered) {
        flush.hopArrived();
        int count = 0;
        flush.flushPendingNow([&](const PlaylistChangesPtr &changes) {
            delivered.push_back(changes);
            count++;
        });
        return count;
    }
};

void testOneHopPerBurst() {
    g_context = "one hop for what comes before it";
    {
        Hops h;
        h.flush.noteInserted(kList, 0, 1, 10);
        h.flush.noteModified(kList, {{3, 4}}, 11);
        h.flush.noteTracksChanged();
        CHECK_EQ(h.armed, 1, "the first note armed it, the rest joined");
        CHECK(h.flush.hasPending(), "waiting");

        std::vector<PlaylistChangesPtr> delivered;
        CHECK_EQ(h.arrive(delivered), 1, "the hop takes it");
        CHECK(!h.flush.hasPending(), "nothing left");
        CHECK_EQ(delivered[0]->insertions, 1, "one insert heard");
        CHECK_EQ(delivered[0]->modifications, 1, "one modify");
        CHECK_EQ(delivered[0]->trackChanges, 1, "one metadb note");

        h.flush.noteRemoved(kList, {{0, 1}}, 11, 10);
        CHECK_EQ(h.armed, 2, "a note after the hop arms another");
    }

    g_context = "a handler's take before the hop";
    {
        Hops h;
        h.flush.noteInserted(kList, 0, 1, 10);
        int handed = 0;
        h.flush.flushPendingNow([&](const PlaylistChangesPtr &) { handed++; });
        CHECK_EQ(handed, 1, "the handler's flush has it");

        h.flush.noteModified(kList, {{0, 1}}, 11);
        CHECK_EQ(h.armed, 1, "the hop is still on its way, so this joins it");

        std::vector<PlaylistChangesPtr> delivered;
        CHECK_EQ(h.arrive(delivered), 1, "and the hop takes what came after the take");
        CHECK_EQ(delivered[0]->insertions, 0, "not the insert again");
        CHECK_EQ(delivered[0]->modifications, 1, "the modify");
        CHECK_EQ(h.arrive(delivered), 0, "a hop with nothing waiting hands on nothing");
    }

    g_context = "nothing noted";
    {
        Hops h;
        CHECK(!h.flush.take(), "null");
        CHECK_EQ(h.armed, 0, "no hop");
    }

    // on_items_replaced (p9-design P9-D14, N14): a modify as far as groups and the counts go, whose delta says its tracks
    // moved, which a modify's doesn't.
    g_context = "a replace";
    {
        Hops h;
        h.flush.noteReplaced(kList, {{3, 4}}, 10);
        h.flush.noteModified(kOtherList, {{0, 1}}, 20, true);
        std::vector<PlaylistChangesPtr> delivered;
        CHECK_EQ(h.arrive(delivered), 1, "one flush");
        CHECK_EQ(delivered[0]->modifications, 1, "counted as a modify");
        CHECK_EQ(delivered[0]->boundNotes, 1, "the bound modify apart");
        CHECK_EQ(delivered[0]->deltas.size(), 2, "a delta each");
        if (delivered[0]->deltas.size() == 2) {
            const PlaylistDelta &replaced = delivered[0]->deltas[0];
            CHECK(replaced.edits.size() == 1 && replaced.edits[0].kind == PlaylistEdit::Modify, "its edit a modify");
            CHECK(replaced.movesTracks, "its tracks moved");
            CHECK(!delivered[0]->deltas[1].movesTracks, "the modify's didn't");
        }
        h.flush.noteReplaced(kList, {{0, 1}}, 10, true);
        delivered.clear();
        CHECK_EQ(h.arrive(delivered), 1, "a bound replace");
        CHECK_EQ(delivered[0]->boundNotes, 1, "counted as a bound note");
        CHECK(delivered[0]->deltas.size() == 1 && delivered[0]->deltas[0].movesTracks && delivered[0]->deltas[0].bound,
              "a bound delta whose tracks moved");
    }
}

void testWhatOneFlushHolds() {
    g_context = "a burst of one-by-one removals is one edit";
    {
        Hops h;
        for (size_t i = 0; i < 100; i++) h.flush.noteRemoved(kList, {{0, 1}}, 1000 - i, 999 - i);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->removals, 100, "every event counted");
        CHECK_EQ(changes->deltas.size(), 1, "one playlist");
        CHECK(!changes->deltas[0].replaceAll, "a shape the accumulator keeps");
        CHECK_EQ(changes->deltas[0].edits.size(), 1, "one removal");
        CHECK_EQ(changes->deltas[0].edits[0].ranges[0].end, 100, "of the first 100");
        CHECK_EQ(changes->deltas[0].newCount, 900, "leaving 900");
    }

    g_context = "a clear and an add";
    {
        Hops h;
        h.flush.noteRemoved(kList, {{0, 50}}, 50, 0);
        h.flush.noteInserted(kList, 0, 7, 0);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(h.armed, 1, "one hop");
        CHECK(changes->deltas[0].replaceAll, "the list is new");
        CHECK(changes->deltas[0].emptied, "it was empty in between");
        CHECK_EQ(changes->deltas[0].newCount, 7, "with what was added");
    }

    g_context = "ten metadb notes and one modify";
    {
        Hops h;
        for (int i = 0; i < 10; i++) h.flush.noteTracksChanged();
        h.flush.noteModified(kList, {{5, 6}}, 100);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(h.armed, 1, "one hop");
        CHECK_EQ(changes->trackChanges, 10, "all ten");
        CHECK_EQ(changes->modifications, 1, "and the modify");
        CHECK(changes->touchesPlaylist(), "which is the playlist's");
        CHECK_EQ(changes->deltas.size(), 1, "one delta");
    }

    g_context = "metadb notes alone";
    {
        Hops h;
        h.flush.noteTracksChanged();
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK(changes != nullptr, "something to take");
        CHECK(!changes->touchesPlaylist(), "no playlist event");
        CHECK(!changes->touchesActivePlaylist(), "the active one's neither");
        CHECK(changes->deltas.empty(), "and no delta");
    }

    g_context = "notes for two playlists";
    {
        Hops h;
        h.flush.noteInserted(kList, 0, 1, 10);
        h.flush.noteInserted(kOtherList, 0, 1, 20);
        h.flush.noteModified(kList, {{0, 1}}, 11);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->deltas.size(), 3, "a delta each time the playlist changes");
        CHECK(changes->deltas[0].ref == kList && changes->deltas[1].ref == kOtherList && changes->deltas[2].ref == kList,
              "oldest first");
    }

    g_context = "a reorder that moved nothing";
    {
        Hops h;
        h.flush.noteReordered(kList, std::nullopt, 10);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(h.armed, 1, "the event still arms");
        CHECK_EQ(changes->reorders, 1, "and counts, as a panel refreshed for it before");
        CHECK(changes->deltas.empty(), "with no edit");
        CHECK(changes->touchesPlaylist(), "it's the playlist's");
        CHECK(changes->touchesActivePlaylist(), "heard by the panels' own callback");
    }

    g_context = "a reorder";
    {
        Hops h;
        h.flush.noteReordered(kList, IndexRange{4, 9}, 100);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->deltas[0].edits.size(), 1, "an edit");
        CHECK_EQ(changes->deltas[0].edits[0].kind, PlaylistEdit::Reorder, "a reorder");
        CHECK_EQ(changes->deltas[0].edits[0].ranges[0].begin, 4, "from the first moved");
        CHECK_EQ(changes->deltas[0].edits[0].ranges[0].end, 9, "to the last");
    }
}

// The bound callback's notes (D207): a watched playlist's item events while another is active.
void testBoundNotes() {
    g_context = "bound: flagged notes counted apart";
    {
        Hops h;
        h.flush.noteInserted(kOtherList, 0, 2, 20, true);
        h.flush.noteRemoved(kOtherList, {{0, 1}}, 22, 21, true);
        h.flush.noteModified(kOtherList, {{3, 4}}, 21, true);
        h.flush.noteReordered(kOtherList, IndexRange{4, 6}, 21, true);
        h.flush.noteReordered(kOtherList, std::nullopt, 21, true);
        CHECK_EQ(h.armed, 1, "they arm the one hop as any note does");
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->boundNotes, 5, "every one, a reorder that moved nothing among them");
        CHECK_EQ(changes->insertions + changes->removals + changes->modifications + changes->reorders, 0,
                 "none by kind, which the h_* marks count");
        CHECK(changes->touchesPlaylist(), "a playlist's events");
        CHECK(!changes->touchesActivePlaylist(), "but none the panels' own callback heard");
        CHECK_EQ(changes->deltas.size(), 1, "one delta");
        CHECK(changes->deltas[0].bound, "flagged");
        CHECK(changes->deltas[0].ref == kOtherList, "for the watched playlist");
        CHECK_EQ(changes->deltas[0].newCount, 21, "with what's there after");
    }

    g_context = "bound: beside the active playlist's";
    {
        Hops h;
        h.flush.noteInserted(kList, 0, 1, 10);
        h.flush.noteInserted(kOtherList, 0, 1, 20, true);
        h.flush.noteTracksChanged();
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->insertions, 1, "the active playlist's insert");
        CHECK_EQ(changes->boundNotes, 1, "and the watched one's apart");
        CHECK_EQ(changes->trackChanges, 1, "the metadb note");
        CHECK_EQ(changes->deltas.size(), 2, "a delta each");
        CHECK(!changes->deltas[0].bound && changes->deltas[1].bound, "only the watched one's flagged");
    }

    g_context = "bound: a flag change splits deltas";
    {
        // The watched playlist becomes active between two notes: the bound callback's first, then the panels' own.
        Hops h;
        h.flush.noteInserted(kOtherList, 0, 1, 20, true);
        h.flush.noteInserted(kOtherList, 0, 1, 21);
        h.flush.noteInserted(kOtherList, 0, 1, 22, true);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->deltas.size(), 3, "a delta each time the flag changes, on one playlist");
        CHECK(changes->deltas[0].bound && !changes->deltas[1].bound && changes->deltas[2].bound, "oldest first");
        CHECK(changes->deltas[0].ref == kOtherList && changes->deltas[1].ref == kOtherList &&
                  changes->deltas[2].ref == kOtherList,
              "all the same playlist");
        CHECK_EQ(changes->deltas[0].newCount, 21, "each from the count the one before left");
        CHECK_EQ(changes->deltas[1].newCount, 22, "the next");
        CHECK_EQ(changes->deltas[2].newCount, 23, "and the last");
        CHECK_EQ(changes->insertions, 1, "one by kind");
        CHECK_EQ(changes->boundNotes, 2, "two apart");
    }

    g_context = "bound: one flag keeps one delta";
    {
        Hops h;
        for (size_t i = 0; i < 10; i++) h.flush.noteRemoved(kOtherList, {{0, 1}}, 100 - i, 99 - i, true);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->deltas.size(), 1, "one delta");
        CHECK_EQ(changes->deltas[0].edits.size(), 1, "the burst as one removal, as unflagged notes merge");
        CHECK_EQ(changes->deltas[0].newCount, 90, "leaving 90");
    }

    g_context = "bound: unflagged by default";
    {
        Hops h;
        h.flush.noteModified(kList, {{0, 1}}, 10);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK(!changes->deltas[0].bound, "the panels' own callback's");
        CHECK_EQ(changes->boundNotes, 0, "none apart");
    }

    g_context = "bound: removals counted apart too";
    {
        Hops h;
        h.flush.noteRemoved(kOtherList, {{0, 1}}, 20, 19, true);
        h.flush.noteRemoved(kOtherList, {{0, 1}}, 19, 18, true);
        h.flush.noteInserted(kOtherList, 0, 1, 18, true);
        h.flush.noteRemoved(kList, {{0, 1}}, 10, 9);
        const PlaylistChangesPtr changes = h.flush.take();
        CHECK_EQ(changes->boundRemovals, 2, "the watched playlist's two");
        CHECK_EQ(changes->boundNotes, 3, "among its three notes");
        CHECK_EQ(changes->removals, 1, "the active playlist's apart");
    }
}

FlushMarkCounts marksOf(const std::function<void(PlaylistChangeFlush &)> &notes) {
    Hops h;
    notes(h.flush);
    const PlaylistChangesPtr changes = h.flush.take();
    return changes ? flushMarkCounts(*changes) : FlushMarkCounts();
}

bool sameMarks(const FlushMarkCounts &got, size_t added, size_t removed, size_t reordered, size_t modified,
               size_t boundEdits) {
    return got.added == added && got.removed == removed && got.reordered == reordered && got.modified == modified &&
           got.boundEdits == boundEdits;
}

// What a flush marks (PlaylistCallbacks.mm, flushPendingNow): the h_* item marks the panels' own callback's notes,
// b_edits the bound callback's (D207). With no bound note, b_edits is 0 and the h_* marks are what they were before W4.
void testFlushMarks() {
    g_context = "marks: the active playlist's notes, as before";
    {
        const FlushMarkCounts marks = marksOf([](PlaylistChangeFlush &flush) {
            flush.noteInserted(kList, 0, 1, 10);
            flush.noteInserted(kList, 0, 1, 11);
            flush.noteRemoved(kList, {{0, 1}}, 12, 11);
            flush.noteReordered(kList, IndexRange{0, 2}, 11);
            flush.noteReordered(kList, std::nullopt, 11);
            flush.noteModified(kList, {{3, 4}}, 11);
            flush.noteTracksChanged();
        });
        CHECK(sameMarks(marks, 2, 1, 2, 1, 0), "h_added 2, h_removed 1, h_reordered 2, h_modified 1, no b_edits");
    }

    g_context = "marks: a bound replace";
    {
        // X1's clear and add on a watched playlist while another is active: two notes, one b_edits, no h_*.
        const FlushMarkCounts marks = marksOf([](PlaylistChangeFlush &flush) {
            flush.noteRemoved(kOtherList, {{0, 10000}}, 10000, 0, true);
            flush.noteInserted(kOtherList, 0, 50000, 0, true);
        });
        CHECK(sameMarks(marks, 0, 0, 0, 0, 2), "b_edits 2 and nothing else");
    }

    g_context = "marks: every kind of bound note";
    {
        const FlushMarkCounts marks = marksOf([](PlaylistChangeFlush &flush) {
            flush.noteInserted(kOtherList, 0, 1, 20, true);
            flush.noteRemoved(kOtherList, {{0, 1}}, 21, 20, true);
            flush.noteReordered(kOtherList, IndexRange{1, 3}, 20, true);
            flush.noteReordered(kOtherList, std::nullopt, 20, true);
            flush.noteModified(kOtherList, {{0, 1}}, 20, true);
        });
        CHECK(sameMarks(marks, 0, 0, 0, 0, 5), "b_edits counts each, a reorder that moved nothing among them");
    }

    g_context = "marks: both callbacks' in one flush";
    {
        const FlushMarkCounts marks = marksOf([](PlaylistChangeFlush &flush) {
            flush.noteModified(kList, {{0, 1}}, 10);
            flush.noteModified(kOtherList, {{0, 1}}, 20, true);
            flush.noteInserted(kList, 0, 1, 10);
        });
        CHECK(sameMarks(marks, 1, 0, 0, 1, 1), "each counted by its own mark");
    }

    g_context = "marks: metadb notes alone";
    {
        const FlushMarkCounts marks = marksOf([](PlaylistChangeFlush &flush) { flush.noteTracksChanged(); });
        CHECK(sameMarks(marks, 0, 0, 0, 0, 0), "no item mark: h_metadb is the flush's own, from its tracks");
    }
}

// A mask as the host's bit_array is, with find_first as its default does it, counting reads.
struct Mask {
    std::vector<bool> bits;
    mutable size_t reads = 0;
    size_t findFirst(bool value, size_t begin, size_t end) const {
        for (size_t i = begin; i < end; i++) {
            reads++;
            if (bits[i] == value) return i;
        }
        return end;
    }
};

std::vector<IndexRange> plainRanges(const std::vector<bool> &bits) {
    std::vector<IndexRange> ranges;
    for (size_t i = 0; i < bits.size(); i++) {
        if (!bits[i]) continue;
        if (!ranges.empty() && ranges.back().end == i) {
            ranges.back().end++;
        } else {
            ranges.push_back({i, i + 1});
        }
    }
    return ranges;
}

bool sameRanges(const std::vector<IndexRange> &a, const std::vector<IndexRange> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].begin != b[i].begin || a[i].end != b[i].end) return false;
    }
    return true;
}

std::vector<IndexRange> rangesOf(const Mask &mask) {
    return rangesOfMask(mask.bits.size(), [&](bool value, size_t begin, size_t end) {
        return mask.findFirst(value, begin, end);
    });
}

void testRangesOfMask() {
    g_context = "a mask as ranges";
    const std::vector<std::vector<bool>> cases = {
        {},
        {false, false, false},
        {true, true, true},
        {true, false, false},
        {false, false, true},
        {true, false, true, false, true},
        {false, true, true, false, true, true, true, false},
    };
    for (const auto &bits : cases) {
        Mask mask{bits};
        CHECK(sameRanges(rangesOf(mask), plainRanges(bits)), "the same as a walk");
        CHECK(mask.reads <= bits.size(), "each bit read once at most");
    }

    g_context = "random masks";
    std::mt19937 random(19);
    for (int round = 0; round < 500; round++) {
        std::vector<bool> bits(random() % 64);
        for (size_t i = 0; i < bits.size(); i++) bits[i] = random() % 3 == 0;
        Mask mask{bits};
        CHECK(sameRanges(rangesOf(mask), plainRanges(bits)), "the same as a walk");
    }
}

void testReorderedSpan() {
    g_context = "what a reorder moved";
    const std::vector<size_t> same = {0, 1, 2, 3};
    CHECK(!reorderedSpan(same.data(), same.size()).has_value(), "nothing moved");
    CHECK(!reorderedSpan(nullptr, 0).has_value(), "an empty list");

    const std::vector<size_t> ends = {3, 1, 2, 0};
    auto span = reorderedSpan(ends.data(), ends.size());
    CHECK(span && span->begin == 0 && span->end == 4, "the ends swapped: all of it");

    const std::vector<size_t> middle = {0, 1, 4, 2, 3, 5, 6};
    span = reorderedSpan(middle.data(), middle.size());
    CHECK(span && span->begin == 2 && span->end == 5, "a track moved back two: the three it passed");

    const std::vector<size_t> last = {0, 1, 3, 2};
    span = reorderedSpan(last.data(), last.size());
    CHECK(span && span->begin == 2 && span->end == 4, "the last two swapped");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testOneHopPerBurst();
        testWhatOneFlushHolds();
        testBoundNotes();
        testFlushMarks();
        testRangesOfMask();
        testReorderedSpan();
    }
    TEST_MAIN_END();
}
