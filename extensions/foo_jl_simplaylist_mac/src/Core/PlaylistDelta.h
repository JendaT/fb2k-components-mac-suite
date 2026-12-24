//
//  PlaylistDelta.h
//  foo_simplaylist_mac
//
//  What happened to one playlist's tracks in one turn, as values, and what that does to a layout.
//  The host's masks are only good inside its callback, so whoever gets one turns it into ranges at
//  once and notes them here. No SDK here. The callbacks feed the accumulator (S19), and planRefresh
//  is what the panel decides a flush by (S20).
//
//  Tested by Tests/PlaylistDeltaTests.mm.
//

#pragma once

#include "DetectionCore.h"
#include "GroupLayout.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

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
    // Noted by the bound callback: an item event on a playlist a bound panel watches while another one was
    // active (D207). The panels' own callback notes the active playlist's, unflagged. Only what reaches the
    // panels differs: a session's "notes name another list" refresh goes by unflagged deltas alone
    // (PlaylistViewportSession::applyChanges).
    bool bound = false;
    // An add, a remove, a reorder or a replace was noted, whatever became of the edits (replaceAll keeps none): the
    // tracks or their order changed, which ends a header sort's mark on this playlist (p9-design P9-D14, N14). A change of
    // the tracks' tags in place (a modify) leaves it false.
    bool movesTracks = false;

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
// since a flush is meant to come first and a missed one mustn't lose or mix up anything. So do
// notes with the other bound flag (PlaylistDelta::bound), as when a watched playlist becomes active.
class PlaylistChangeAccumulator {
public:
    void noteInserted(const PlaylistRef &ref, size_t at, size_t count, size_t oldCount, bool bound = false);
    // removed is in the positions the tracks had before this removal.
    void noteRemoved(const PlaylistRef &ref, std::vector<IndexRange> removed, size_t oldCount, size_t newCount,
                     bool bound = false);
    // replaced: on_items_replaced's (other tracks in the same places), a modify as far as groups go, which also sets
    // movesTracks; on_items_modified's (the same tracks, their tags changed) leaves it as it is.
    void noteModified(const PlaylistRef &ref, std::vector<IndexRange> ranges, size_t count, bool bound = false,
                      bool replaced = false);
    void noteReordered(const PlaylistRef &ref, size_t first, size_t lastPlusOne, size_t count, bool bound = false);

    bool hasPending() const { return !m_pending.empty(); }
    // The oldest delta. An empty one, with no edits, if nothing's pending.
    PlaylistDelta take();

private:
    PlaylistDelta &deltaFor(const PlaylistRef &ref, bool bound);
    void note(const PlaylistRef &ref, PlaylistEdit edit, bool valid, bool bound, bool movesTracks);

    std::vector<PlaylistDelta> m_pending;
};

struct AppliedDelta {
    // Null if the layout can't be shifted and the list has to be detected again: replaceAll, a delta
    // that doesn't start from its item count, a layout that's neither full, flat nor a window, or a
    // window an edit reaches.
    //
    // It meets the model's preconditions, so it can be shown, but it isn't a result: inside dirty
    // its groups and durations are only what's left of the old ones. Don't cache it. It has no
    // fingerprint.
    GroupLayoutPtr shifted;
    // One span, in the new positions, holding everything that changed: scattered edits make a wide
    // one. What's before it is as it was, and what's after it is the same tracks in the same order.
    // Empty at the list's end when a removal left only that to look at. Unset if no track needs
    // reading: no edits and nothing dirty before, or nothing left. For a window it's outside the
    // window, whose groups need no reading.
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
//
// dirty is what old still had to read, in old's positions, as a layout shifted before has. It comes
// out moved through the edits and joined with theirs, so a layout shifted twice still has one span
// to read, and detecting it gives what detecting the whole list does.
//
// A window (detectWindow, with estimated groups around it) moves as a whole only if no edit reaches
// its tracks or the track either side of them: dirty, a track wider each way, stays clear of
// [detectedBegin, detectedEnd) as they now are. Its groups are then the same tracks' in the same order,
// still what a full scan has over that range, and detectedBegin and detectedEnd move with them. Otherwise
// it's null, and the window has to be read again.
AppliedDelta applyDelta(const GroupLayout &old, const PlaylistDelta &delta,
                        std::optional<IndexRange> dirty = std::nullopt);

// Whether dirty, a track wider each way, reaches [begin, end): the window rule above, for a window's
// tracks and the track either side of them. An empty dirty is the group before it, so it widens the same
// way. An empty [begin, end) is always reached.
bool reaches(const IndexRange &dirty, size_t begin, size_t end);

// Where a track now is after these deltas, oldest first: PlaylistDelta::translateIndex through each.
size_t translateIndex(const std::vector<const PlaylistDelta *> &deltas, size_t index);

// How the list of oldCount tracks before these deltas, oldest first, becomes the list after them (PlaylistHost.h): what
// each edit inserted, modified or reordered is taken from the playlist, and the rest is the list before, in order, less
// what was removed. None for a delta that's replaceAll or was emptied, counts that don't follow on from oldCount, or an
// edit whose ranges aren't sorted and apart. Its runs go by the edits, not the list: a one-track edit is three at most,
// and takes one track (E1). Each edit is one walk over the runs so far, so one of thousands of scattered ranges, as a
// search's selection in a shuffled list makes, costs what its ranges do, not their square: it runs on main in a flush.
std::optional<TrackPatch> trackPatchFor(const std::vector<const PlaylistDelta *> &deltas, size_t oldCount);

// A track a patch keeps, to compare before building on the list before (PlaylistHost::snapshotPatched): at `now` in the
// list after, from `before` in the list before.
struct PatchCheck {
    size_t now = 0;
    size_t before = 0;
};
inline constexpr size_t kPatchCheckEdges = 16;      // places the edits changed, looked at by turns across the patch
inline constexpr size_t kPatchCheckNeighbours = 2;  // kept tracks each side of such a place
inline constexpr size_t kPatchCheckSpread = 32;     // places across the list, the first and the last among them
// Where a host compares the list before with the playlist before it builds on it (E1): a flush builds on it only for edits
// it heard, and an edit it didn't hear that kept the count would be built into the list for good, as no whole copy comes
// after. The kept tracks next to each place the edits changed, kPatchCheckNeighbours each side, at up to kPatchCheckEdges
// of those places spread over the patch's, and the kept tracks among kPatchCheckSpread places spread over the list. In the
// list after's order, each once: at most 2 * 2 * 16 + 32 = 96, whatever the list or the edits, and one walk over the runs.
// It sees an edit it didn't hear at or next to those; not one elsewhere, such as a track replaced or two swapped in the
// middle of a run, away from the spread.
std::vector<PatchCheck> patchCheckPlaces(const TrackPatch &patch);

// How many tracks a span may read on main, inline, before it goes off main with the shifted layout up
// meanwhile. The design's 512 is lowered: at a first read's 47 us a track (the 10k fixture's first visit,
// S16, the high end of D102 and D104) 512 is 24 ms, and at D103's 65 us 33 ms, one and a half to two
// frames at 60 Hz. 256 is 12 and 17 ms there, one frame. A span the list has read already this session
// costs a fraction of that, and a one-track edit's is two groups and a track or two.
inline constexpr size_t kInlineSpanTracks = 256;

// What a flush does to the layout that's up (speed design 8.5): for the panel, and for the tables that
// stand in for it.
struct RefreshPlan {
    enum Kind {
        // Nothing to build on: replaceAll, edits that don't follow on from the count, a window an edit
        // reaches, no groups up, or none left. Open the list again where it lands, as a refresh did
        // before S20: a window if the count changed, the full layout kept and checked if it didn't.
        Redetect,
        // No edit, and nothing that was dirty before: the layout and whatever is running stay.
        Unchanged,
        // A window, moved as a whole. Its correction has to start again on the tracks as they are.
        ShiftWindow,
        // A full layout, shifted, with dirty to read. Inline if reads is within kInlineSpanTracks,
        // otherwise off main with the shifted layout up meanwhile, which isn't to be cached.
        Span,
    };
    Kind kind = Redetect;
    GroupLayoutPtr shifted;           // ShiftWindow and Span; Unchanged's is what's up
    std::optional<IndexRange> dirty;  // Span: in the new positions, with what was dirty before in it
    size_t reads = 0;                 // Span: spanReadBound

    bool readsInline() const { return kind == Span && reads <= kInlineSpanTracks; }
};

// shown is what's up and shownDirty what it still has to read, deltas the list's, oldest first.
RefreshPlan planRefresh(const GroupLayout &shown, const std::optional<IndexRange> &shownDirty,
                        const std::vector<const PlaylistDelta *> &deltas);

}  // namespace simplaylist
