//
//  PlaylistChangeFlush.h
//  foo_simplaylist_mac
//
//  What the host's item and metadb callbacks have said since the panels last heard, and the one hop
//  to main that takes it to them (speed design 8.4). The first note arms that hop, and every note
//  until it runs joins it, so a turn's events reach a panel as one change. A handler that reads the
//  rows takes what's waiting first (flushPendingNow in Integration/PlaylistCallbacks.mm), so what it
//  reads doesn't depend on which block the main queue runs first.
//
//  Main thread only, as the callbacks are. No SDK here: the callbacks turn masks and orders into
//  ranges with the helpers at the end, while they're still good, and keep the metadb's own list
//  themselves. Tested by Tests/PlaylistChangeFlushTests.mm and the viewport tables q and r.
//

#pragma once

#include "PlaylistDelta.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include <atomic>
#include <cstddef>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

namespace simplaylist {

// One flush: the same for every panel, and nobody changes it once it's taken.
struct PlaylistChanges {
    std::vector<PlaylistDelta> deltas;  // oldest first, a new one each time the notes change playlist or bound flag

    // Callbacks heard, by kind. A note the accumulator found nothing in still counts here: the
    // event came, and a panel refreshes for it as it did for each event. The panels' own callback's
    // notes only, the active playlist's, which the h_* marks count.
    size_t insertions = 0;
    size_t removals = 0;
    size_t reorders = 0;
    size_t modifications = 0;  // items modified or replaced
    size_t trackChanges = 0;   // metadb notes, whatever playlist their tracks are in
    // The bound callback's item notes, of any kind (PlaylistDelta::bound, D207): a watched playlist's while another was
    // active. Counted apart, so the h_* marks stay what they were.
    size_t boundNotes = 0;
    // Of those, the removals: a bound panel refreshes a removal of its own playlist's with implicit animations off, as
    // a panel on the active playlist does one the panels' own callback heard.
    size_t boundRemovals = 0;

    // The panels' own callback heard an item event: on the playlist active then.
    bool touchesActivePlaylist() const { return insertions + removals + reorders + modifications > 0; }
    bool touchesPlaylist() const { return touchesActivePlaylist() || boundNotes > 0; }
};
using PlaylistChangesPtr = std::shared_ptr<const PlaylistChanges>;

// The marks a flush makes once it has the panels' changes in hand (Integration/PlaylistCallbacks.mm, flushPendingNow),
// each with how many notes it stands for, none at 0. h_added, h_removed, h_reordered and h_modified: the panels' own
// callback's notes by kind, the active playlist's, as before the bound callback. b_edits: the bound callback's, of any
// kind (D207). A bound edit marks no h_*, so with no bound panel the marks and listops are what they were.
struct FlushMarkCounts {
    size_t added = 0;
    size_t removed = 0;
    size_t reordered = 0;
    size_t modified = 0;
    size_t boundEdits = 0;
};

inline FlushMarkCounts flushMarkCounts(const PlaylistChanges &changes) {
    FlushMarkCounts counts;
    counts.added = changes.insertions;
    counts.removed = changes.removals;
    counts.reordered = changes.reorders;
    counts.modified = changes.modifications;
    counts.boundEdits = changes.boundNotes;
    return counts;
}

class PlaylistChangeFlush {
public:
    // Schedules one hop to main, which calls hopArrived and then takes what's waiting.
    using Arm = std::function<void()>;

    explicit PlaylistChangeFlush(Arm arm) : m_arm(std::move(arm)) {}
    PlaylistChangeFlush(const PlaylistChangeFlush &) = delete;
    PlaylistChangeFlush &operator=(const PlaylistChangeFlush &) = delete;

    // bound: the bound callback's note (PlaylistDelta::bound), counted in boundNotes and not by its kind.
    void noteInserted(const PlaylistRef &ref, size_t at, size_t count, size_t oldCount, bool bound = false) {
        m_accumulator.noteInserted(ref, at, count, oldCount, bound);
        heard(m_changes.insertions, bound);
    }
    void noteRemoved(const PlaylistRef &ref, std::vector<IndexRange> removed, size_t oldCount, size_t newCount,
                     bool bound = false) {
        m_accumulator.noteRemoved(ref, std::move(removed), oldCount, newCount, bound);
        if (bound) m_changes.boundRemovals++;
        heard(m_changes.removals, bound);
    }
    void noteModified(const PlaylistRef &ref, std::vector<IndexRange> ranges, size_t count, bool bound = false) {
        m_accumulator.noteModified(ref, std::move(ranges), count, bound);
        heard(m_changes.modifications, bound);
    }
    // on_items_replaced: a modify, counted as one, whose delta also says its tracks moved (PlaylistDelta::movesTracks).
    void noteReplaced(const PlaylistRef &ref, std::vector<IndexRange> ranges, size_t count, bool bound = false) {
        m_accumulator.noteModified(ref, std::move(ranges), count, bound, true);
        heard(m_changes.modifications, bound);
    }
    // A span from the first track that moved to the last, empty if none did.
    void noteReordered(const PlaylistRef &ref, std::optional<IndexRange> moved, size_t count, bool bound = false) {
        if (moved) m_accumulator.noteReordered(ref, moved->begin, moved->end, count, bound);
        heard(m_changes.reorders, bound);
    }
    // Which tracks is the caller's to keep: a metadb handle isn't for Core.
    void noteTracksChanged() {
        m_changes.trackChanges++;
        noted();
    }

    bool hasPending() const { return m_pending; }

    // The armed hop has come. A note from here on arms another.
    void hopArrived() { m_armed.store(false); }

    // All that's waiting, or null if nothing is. Anything noted after this is the next flush's.
    PlaylistChangesPtr take() {
        if (!m_pending) return nullptr;
        auto changes = std::make_shared<PlaylistChanges>(std::move(m_changes));
        while (m_accumulator.hasPending()) changes->deltas.push_back(m_accumulator.take());
        m_changes = PlaylistChanges();
        m_pending = false;
        return changes;
    }

    // What arrives at one panel. Taken once and handed to each, so they all get the same.
    template <class Deliver>
    void flushPendingNow(const Deliver &deliver) {
        if (PlaylistChangesPtr changes = take()) deliver(changes);
    }

private:
    // An item note: counted by its kind, or as a bound one.
    void heard(size_t &kind, bool bound) {
        (bound ? m_changes.boundNotes : kind)++;
        noted();
    }

    // The pattern the playing-playlist guard's and the library sort's deferred checks use
    // (Integration/PlayingPlaylistGuard.mm, LibrarySelectionSort.mm): one test-and-set, so two notes
    // can't both see it unarmed and schedule two hops.
    void noted() {
        m_pending = true;
        bool expected = false;
        if (m_armed.compare_exchange_strong(expected, true)) m_arm();
    }

    Arm m_arm;
    PlaylistChangeAccumulator m_accumulator;
    PlaylistChanges m_changes;
    bool m_pending = false;
    std::atomic<bool> m_armed{false};
};

// A host mask as ranges, sorted and apart, over [0, count). findFirst(value, begin, end) is the
// first index in [begin, end) whose bit is value, or end: bit_array::find_first, which the mask's
// own class can answer faster than one get per track.
template <class FindFirst>
std::vector<IndexRange> rangesOfMask(size_t count, const FindFirst &findFirst) {
    std::vector<IndexRange> ranges;
    for (size_t begin = findFirst(true, 0, count); begin < count;) {
        const size_t end = findFirst(false, begin + 1, count);
        ranges.push_back({begin, end});
        // The bit at end is known to be clear.
        begin = end + 1 < count ? findFirst(true, end + 1, count) : count;
    }
    return ranges;
}

// What on_items_reordered's order moved: order[i] is where the track now at i was. From the first
// track not where it was to the last, or nothing if every one is.
inline std::optional<IndexRange> reorderedSpan(const size_t *order, size_t count) {
    size_t first = 0;
    while (first < count && order[first] == first) first++;
    if (first == count) return std::nullopt;
    size_t last = count - 1;
    while (order[last] == last) last--;
    return IndexRange{first, last + 1};
}

}  // namespace simplaylist
