//
//  ShowHold.h
//  foo_simplaylist_mac
//
//  Whether the Browser still holds a jl_search element's Show (unified-search design S43). It does while both are true:
//  - its origin's generation is the one the Show wrote: each Show draws a fresh random one (JLPlayRouterCore.h's show);
//  - it holds the Show's set of tracks, in any order. A sort, a drag reorder and a tag change keep the hold. An insert, a
//    removal, another Show or an undo to another list ends it, and a redo back to the Show's list restores it.
//
//  The pieces:
//  - TrackSet: how many tracks and an order-free hash of them, the sum mod 2^64 of each track's mixed key, so a track in
//    twice counts twice. The key is the router's trackKey, a hash of the path and subsong.
//  - SetMarks: a mark per playlist, moved by the host's callback when items are added, removed or replaced, not when they
//    are reordered or modified (Integration/LayoutCache.h's markPlaylistItems, beside the layout marks).
//  - ShowHold: what a Show left, and holdsShow, which checks it: the generation, then the mark. With the mark unmoved that
//    is all, in constant time. A moved mark asks for the count, and only an equal count for the hash over the whole
//    playlist, on main; the answer is kept with the mark it was for, so it is asked once a set change.
//
//  Users: Integration/PlayRouterService.mm makes and checks holds, Integration/LocalSourceProvider.mm hashes a resolve's
//  tracks on its search queue, Integration/SourceHost.mm keeps a session's hold. Tested by tests/ShowHoldTests.cpp;
//  compiled as plain C++ by Scripts/check_sdk_free.sh.
//
//  Header-only, no SDK and no Foundation.
//

#pragma once

#include "PlaylistRef.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)

// splitmix64's finalizer: a one-to-one mix, so a sum of mixed keys doesn't meet the sums keys that are near each other
// would give.
inline uint64_t mixedTrackKey(uint64_t key) {
    key += 0x9E3779B97F4A7C15ull;
    key = (key ^ (key >> 30)) * 0xBF58476D1CE4E5B9ull;
    key = (key ^ (key >> 27)) * 0x94D049BB133111EBull;
    return key ^ (key >> 31);
}

struct TrackSet {
    uint64_t count = 0;
    uint64_t hash = 0;

    void add(uint64_t trackKey) {
        count++;
        hash += mixedTrackKey(trackKey);
    }
    bool operator==(const TrackSet &other) const { return count == other.count && hash == other.hash; }
};

// Each playlist's set mark: 0 until its first change, then the sequence of its last one. Never forgotten: a playlist's
// GUID never comes back, and an entry is a few words.
class SetMarks {
public:
    void changed(const PlaylistRef &ref) { m_marks[ref] = ++m_last; }
    uint64_t of(const PlaylistRef &ref) const {
        const auto mark = m_marks.find(ref);
        return mark != m_marks.end() ? mark->second : 0;
    }

private:
    std::unordered_map<PlaylistRef, uint64_t, PlaylistRefHash> m_marks;
    uint64_t m_last = 0;
};

// What a Show left in the Browser.
struct ShowHold {
    uint64_t generation = 0;
    uint64_t count = 0;
    std::optional<uint64_t> setHash;  // none: the tracks weren't hashed, and a set change ends the hold
    uint64_t setMark = 0;             // the Browser's, when it last was known to hold the set
    std::optional<uint64_t> goneMark; // the Browser's, when it last was found to hold another set
};

// The hold a Show leaves, from what the Browser is right after the write: none without a generation, or when the Browser's
// count isn't the count of the tracks the router was given.
inline std::optional<ShowHold> showHoldOf(uint64_t generation, uint64_t browserCount, uint64_t givenCount,
                                          std::optional<uint64_t> setHash, uint64_t setMark) {
    if (generation == 0 || browserCount != givenCount) return std::nullopt;
    ShowHold hold;
    hold.generation = generation;
    hold.count = givenCount;
    hold.setHash = setHash;
    hold.setMark = setMark;
    return hold;
}

// Whether the Browser holds the Show now. Reads, each called only when its answer is needed, in this order:
//   std::optional<uint64_t> generation();  the Browser's origin's; none with no Browser or no origin
//   uint64_t setMark();                    the Browser's
//   uint64_t count();                      its tracks
//   uint64_t setHash();                    their set hash: every track read
// The hold takes the mark either answer was for.
template <class Reads>
bool holdsShow(ShowHold &hold, Reads &reads) {
    const std::optional<uint64_t> generation = reads.generation();
    if (hold.generation == 0 || !generation || *generation != hold.generation) return false;
    const uint64_t mark = reads.setMark();
    if (mark == hold.setMark) return true;
    if (hold.goneMark == mark) return false;
    if (hold.setHash && reads.count() == hold.count && reads.setHash() == *hold.setHash) {
        hold.setMark = mark;
        return true;
    }
    hold.goneMark = mark;
    return false;
}

JL_COMPONENT_END
