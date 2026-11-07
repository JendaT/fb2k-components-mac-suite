//
//  PlaylistDelta.h
//  foo_simplaylist_mac
//
//  What happened to one playlist's tracks in one turn, as values, and what that does to a layout.
//  The host's masks are only good inside its callback, so whoever gets one turns it into ranges at
//  once and notes them here. No SDK here. Nothing in the product calls this yet: S19 feeds the
//  accumulator from the callbacks and S20 applies its deltas in the session.
//
//  Tested by Tests/PlaylistDeltaTests.mm.
//

#pragma once

#include "DetectionCore.h"
#include "GroupLayout.h"
#include "PlaylistRef.h"

#include <cstddef>
#include <optional>
#include <vector>

namespace simplaylist {

// More edits than this in one delta and it's cheaper to start over.
inline constexpr size_t kMaxDeltaEdits = 32;

// One change, from oldCount tracks to newCount. Ranges are sorted, apart and not empty.
struct PlaylistEdit {
    enum Kind {
        Insert,   // one range, where the new tracks now are
        Remove,   // where the tracks were
        Modify,   // the tracks' tags or file changed in place
        Reorder,  // one range, from the first track that moved to the last
    };
    Kind kind = Modify;
    size_t oldCount = 0;
    size_t newCount = 0;
    std::vector<IndexRange> ranges;
};

// Each edit starts from the count the one before it left.
struct PlaylistDelta {
    PlaylistRef ref;
    std::vector<PlaylistEdit> edits;

    // The edits are gone and the list has to be detected again. Over kMaxDeltaEdits, a reorder
    // whose span is over a quarter of the list, a list emptied and then added to, or notes that
    // make no sense together, such as counts that don't follow on from each other.
    bool replaceAll = false;
    // The list was empty at some point, so nothing that was in it is there now.
    bool emptied = false;
    // How many tracks the list has after all this.
    size_t newCount = 0;

    // Where a track now is, through inserts and removes. A reorder keeps the index, as a span
    // doesn't say where a track went. A removed track gives its next survivor, or the last track
    // if nothing follows it, or 0 if nothing's left. With replaceAll the index stays, as far as
    // the list still reaches, or is 0 if the list was emptied.
    size_t translateIndex(size_t index) const;
};

// Collects what happens between two flushes. Main thread only. Edits of one kind that amount to
// one edit become one, so a burst of one-by-one removals isn't a burst of edits: modifies with
// modifies, reorders with reorders by their whole span, removals with removals, and an insert with
// an insert that lands in or next to it.
//
// Notes that change nothing are ignored. Notes for another playlist start a delta of their own,
// since a flush is meant to come first and a missed one mustn't lose or mix up anything.
class PlaylistChangeAccumulator {
public:
    void noteInserted(const PlaylistRef &ref, size_t at, size_t count, size_t oldCount);
    // removed is in the positions the tracks had before this removal.
    void noteRemoved(const PlaylistRef &ref, std::vector<IndexRange> removed, size_t oldCount, size_t newCount);
    void noteModified(const PlaylistRef &ref, std::vector<IndexRange> ranges, size_t count);
    void noteReordered(const PlaylistRef &ref, size_t first, size_t lastPlusOne, size_t count);

    bool hasPending() const { return !m_pending.empty(); }
    // The oldest delta. An empty one, with no edits, if nothing's pending.
    PlaylistDelta take();

private:
    PlaylistDelta &deltaFor(const PlaylistRef &ref);
    void note(const PlaylistRef &ref, PlaylistEdit edit, bool valid);

    std::vector<PlaylistDelta> m_pending;
};

struct AppliedDelta {
    // Null if the layout can't be shifted and the list has to be detected again: replaceAll, a
    // layout that isn't full or flat, or a delta that doesn't start from its item count.
    //
    // It meets the model's preconditions, so it can be shown, but it isn't a result: inside dirty
    // its groups and durations are only what's left of the old ones. Don't cache it. It has no
    // fingerprint.
    GroupLayoutPtr shifted;
    // One span, in the new positions, holding everything that changed: scattered edits make a wide
    // one. What's before it is as it was, and what's after it is the same tracks in the same order.
    // Empty at the list's end when a removal left only that to look at. Unset if no track needs
    // reading: no edits, or nothing left.
    std::optional<IndexRange> dirty;
};

// A group's start in a removed range moves to the next survivor. If several land on one the last
// wins, as the survivor is in that group, so a group all of whose tracks went vanishes. One with
// no survivor after it just goes. A start at or after an insert moves up, except that the list's
// first start stays at 0, so the new tracks count as the first group's for now, as tracks inserted
// anywhere else count as the group's before them.
//
// A subgroup's start in a removed range is dropped, since the survivor may not be in that subgroup
// or even that group.
//
// Old with no groups gives a flat layout with everything dirty, as nothing in it was detected.
AppliedDelta applyDelta(const GroupLayout &old, const PlaylistDelta &delta);

}  // namespace simplaylist
