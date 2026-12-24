//
//  RoleListMemo.h
//  foo_simplaylist_mac
//
//  What lets a role panel's band skip its order hash (W18b): for up to two playlists, the list each holds as its origin
//  records it (the Show's generation, count and order hash) and the layout store's mark sequence when that was known.
//  The band's label check (Core/RoleReads.h's heldLabel, K18) hashes every track to tell whether the playlist still holds
//  its origin's list: 200,000 paths at a 200k Browser, twice a Show. An entry says it does without the hash, as long as
//  the store has marked no item event on the playlist since: every item event on every playlist marks it, synchronously,
//  in the host's callback (Integration/LayoutCache.h's markLayoutDirty), and a live playlist's marks only grow.
//
//  It never says a list isn't held: no entry, another list, or a mark since, and the band hashes as before. So a missed
//  entry costs time, never a wrong label. Integration/PlayRouterService.mm makes entries when SimPlaylist's router writes
//  an origin over a list it has just added, and when a hash finds the list held; Tests/RoleListMemoTests.cpp.
//
//  Pure C++, no SDK. Main thread, as the band and the router are.
//

#pragma once

#include "PlaylistRef.h"

#include <cstddef>
#include <cstdint>
#include <vector>

#pragma GCC visibility push(hidden)

namespace simplaylist {

// The list an origin records (jl_router::Origin's gen, count and order): which Show wrote it, and the list it wrote.
struct RoleList {
    uint64_t gen = 0;
    uint64_t count = 0;
    uint64_t order = 0;

    bool operator==(const RoleList &other) const {
        return gen == other.gen && count == other.count && order == other.order;
    }
};

class RoleListMemo {
public:
    // The router's two playlists: Browser and Now Playing.
    static constexpr size_t kEntries = 2;

    // ref holds list as of the store's mark sequence marks. Replaces ref's entry; the newest first, the oldest dropped past
    // kEntries.
    void note(const PlaylistRef &ref, const RoleList &list, uint64_t marks) {
        forget(ref);
        m_entries.insert(m_entries.begin(), Entry{ref, list, marks});
        if (m_entries.size() > kEntries) m_entries.resize(kEntries);
    }

    // Whether ref is known to hold list: an entry for it with that list, and markedSince(ref, entry's marks) false, which
    // GroupCacheStore::markedSince answers (a mark with a greater sequence than the one given).
    template <class MarkedSince>
    bool holds(const PlaylistRef &ref, const RoleList &list, MarkedSince &&markedSince) const {
        for (const Entry &entry : m_entries) {
            if (entry.ref != ref) continue;
            return entry.list == list && !markedSince(ref, entry.marks);
        }
        return false;
    }

    void forget(const PlaylistRef &ref) {
        for (auto it = m_entries.begin(); it != m_entries.end(); ++it) {
            if (it->ref == ref) {
                m_entries.erase(it);
                return;
            }
        }
    }

    size_t size() const { return m_entries.size(); }

private:
    struct Entry {
        PlaylistRef ref;
        RoleList list;
        uint64_t marks = 0;
    };
    std::vector<Entry> m_entries;  // newest first
};

}  // namespace simplaylist

#pragma GCC visibility pop
