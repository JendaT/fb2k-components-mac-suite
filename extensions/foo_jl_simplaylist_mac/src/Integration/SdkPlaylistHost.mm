//
//  SdkPlaylistHost.mm
//  foo_simplaylist_mac
//
//  See SdkPlaylistHost.h.
//

#include "SdkPlaylistHost.h"

#import "PlaylistCallbacks.h"
#include "../Core/PlaylistDelta.h"

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <unordered_set>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

class SdkTrackList final : public TrackList {
public:
    // notesPending: taken while something noted waited for its flush (SimPlaylistCallbackManager::changesPending).
    // hashes: what locationHash has worked out, one a track and 0 where it hasn't, which the list takes and frees;
    // null for none yet.
    SdkTrackList(metadb_handle_list &&handles, bool notesPending, uint64_t *hashes = nullptr)
        : m_handles(std::move(handles)), m_notesPending(notesPending), m_hashes(hashes) {}
    ~SdkTrackList() override { std::free(m_hashes.load(std::memory_order_relaxed)); }
    SdkTrackList(const SdkTrackList &) = delete;
    SdkTrackList &operator=(const SdkTrackList &) = delete;

    size_t count() const override { return m_handles.get_count(); }

    // The location lives on the handle. It's no metadb read, so this is safe to walk on main. Kept once worked out:
    // a fingerprint reads up to 4,096 group starts, a cache miss on the handle and one on its path apiece, about 0.9 ms
    // at 50k, and a list patched from this one keeps what's here for the tracks it keeps (E1). Any thread: a slot is
    // one atomic word, and two threads that work one out write the same value.
    uint64_t locationHash(size_t i) const override {
        uint64_t *hashes = hashSlots();
        if (hashes) {
            const uint64_t known = __atomic_load_n(&hashes[i], __ATOMIC_RELAXED);
            if (known != 0) return known;
        }
        const playable_location &location = m_handles[i]->get_location();
        const uint64_t hash = hashTrackLocation(location.get_path(), location.get_subsong());
        if (hashes) __atomic_store_n(&hashes[i], hash, __ATOMIC_RELAXED);
        return hash;
    }

    const metadb_handle_list &handles() const { return m_handles; }
    bool notesPending() const { return m_notesPending; }
    // For snapshotPatched, on a list nothing else holds: what it moves out it leaves empty.
    metadb_handle_list &handlesToMoveFrom() { return m_handles; }
    // The same: what's worked out of the hashes, null if none is.
    const uint64_t *hashesToCopyFrom() const { return m_hashes.load(std::memory_order_acquire); }

private:
    // Made the first time a hash is asked for: most lists never are, and a list of 0s costs only the pages written.
    uint64_t *hashSlots() const {
        uint64_t *hashes = m_hashes.load(std::memory_order_acquire);
        if (hashes || m_handles.get_count() == 0) return hashes;
        auto *made = static_cast<uint64_t *>(std::calloc(m_handles.get_count(), sizeof(uint64_t)));
        if (!made) return nullptr;
        if (m_hashes.compare_exchange_strong(hashes, made, std::memory_order_acq_rel)) return made;
        std::free(made);
        return hashes;
    }

    // Not const, as snapshotPatched moves from a list it holds the only reference to. Every list is made non-const
    // (std::make_shared<SdkTrackList>), so that's defined; to everyone else it's a const TrackList.
    metadb_handle_list m_handles;
    const bool m_notesPending;
    mutable std::atomic<uint64_t *> m_hashes;
};

// The places a patch takes from the playlist, for one playlist_enum_items over them: a bit_array that finds the next
// one by its ranges rather than a get per track, as the host may walk the mask with find.
class TakenPlaces final : public pfc::bit_array {
public:
    explicit TakenPlaces(std::vector<IndexRange> ranges) : m_ranges(std::move(ranges)) {}

    bool get(t_size n) const override {
        const auto range = firstEndingAfter(n);
        return range != m_ranges.end() && range->begin <= n;
    }

    t_size find(bool val, t_size start, t_ssize count) const override {
        if (count < 0) return pfc::bit_array::find(val, start, count);
        const t_size end = start + (t_size)count;
        const auto range = firstEndingAfter(start);
        t_size at = start;
        if (val) {
            if (range == m_ranges.end()) return end;
            at = std::max(start, range->begin);
        } else if (range != m_ranges.end() && range->begin <= start) {
            at = range->end;  // ranges are apart, so the one after it starts past its end
        }
        return std::min(at, end);
    }

private:
    std::vector<IndexRange>::const_iterator firstEndingAfter(t_size n) const {
        return std::upper_bound(m_ranges.begin(), m_ranges.end(), n,
                                [](t_size value, const IndexRange &range) { return value < range.end; });
    }

    const std::vector<IndexRange> m_ranges;
};

class SdkChangedTracks final : public ChangedTracks {
public:
    explicit SdkChangedTracks(std::shared_ptr<const metadb_handle_list> handles) : m_handles(std::move(handles)) {}

    size_t count() const override { return m_handles ? m_handles->get_count() : 0; }

    // A pointer set against one walk of the list. Indexing either list through metadb_handle_list itself
    // gives a reference, and get_ptr() touches no count.
    std::vector<IndexRange> positionsIn(const TrackList &tracks) const override {
        std::vector<IndexRange> positions;
        if (!m_handles || m_handles->get_count() == 0) return positions;
        std::unordered_set<const metadb_handle *> changed;
        changed.reserve(m_handles->get_count());
        for (t_size i = 0; i < m_handles->get_count(); i++) changed.insert((*m_handles)[i].get_ptr());
        const metadb_handle_list &list = handlesOf(tracks);
        const t_size count = list.get_count();
        for (t_size i = 0; i < count; i++) {
            if (!changed.count(list[i].get_ptr())) continue;
            if (!positions.empty() && positions.back().end == i) {
                positions.back().end = i + 1;
            } else {
                positions.push_back({i, i + 1});
            }
        }
        return positions;
    }

    const std::shared_ptr<const metadb_handle_list> &handles() const { return m_handles; }

private:
    const std::shared_ptr<const metadb_handle_list> m_handles;
};

}  // namespace

const metadb_handle_list &handlesOf(const TrackList &tracks) {
    return dynamic_cast<const SdkTrackList &>(tracks).handles();
}

ChangedTracksPtr makeChangedTracks(std::shared_ptr<const metadb_handle_list> changed) {
    return std::make_shared<const SdkChangedTracks>(std::move(changed));
}

ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) {
    if (!earlier) return later;
    if (!later) return earlier;
    auto merged = std::make_shared<metadb_handle_list>();
    std::unordered_set<const metadb_handle *> seen;
    for (const ChangedTracksPtr &part : {earlier, later}) {
        const std::shared_ptr<const metadb_handle_list> &handles = dynamic_cast<const SdkChangedTracks &>(*part).handles();
        if (!handles) continue;
        for (t_size i = 0; i < handles->get_count(); i++) {
            if (seen.insert((*handles)[i].get_ptr()).second) merged->add_item((*handles)[i]);
        }
    }
    return makeChangedTracks(std::move(merged));
}

std::optional<PlaylistRef> SdkPlaylistHost::activePlaylist() {
    return refAt(playlist_manager::get()->get_active_playlist());
}

bool SdkPlaylistHost::exists(const PlaylistRef &ref) {
    return indexOf(ref) != SIZE_MAX;
}

size_t SdkPlaylistHost::itemCount(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    return index == SIZE_MAX ? 0 : playlist_manager::get()->playlist_get_item_count(index);
}

TrackListPtr SdkPlaylistHost::snapshot(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return nullptr;
    return snapshotAt(index);
}

TrackListPtr SdkPlaylistHost::snapshotAt(t_size index) {
    metadb_handle_list handles;
    playlist_manager::get()->playlist_get_all_items(index, handles);
    return std::make_shared<SdkTrackList>(std::move(handles), SimPlaylistCallbackManager::instance().changesPending());
}

TrackListPtr SdkPlaylistHost::snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                              PatchOutcome *outcome) {
    *outcome = PatchOutcome::Copied;
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return nullptr;
    auto manager = playlist_manager::get();
    const auto *before = dynamic_cast<const SdkTrackList *>(previous.get());
    // Held by nothing else: no job, lookup or other panel reads it, so nobody sees it change, and with this the only
    // reference no other thread can make another.
    const bool canBuildOn = before && previous.use_count() == 1 && !before->notesPending() &&
                            before->count() == patch.oldCount &&
                            manager->playlist_get_item_count(index) == patch.newCount &&
                            !SimPlaylistCallbackManager::instance().changesPending();
    if (!canBuildOn) return snapshotAt(index);

    metadb_handle_list &old = const_cast<SdkTrackList *>(before)->handlesToMoveFrom();
    // What the panel can't vouch for: notes come only from playlist_callback_single, the active playlist's, so an edit made
    // while the host had switched away and back before the panel's switch block ran, with the count kept, was never
    // noted, and the list built on here would keep it wrong, as no whole copy follows. Held to the playlist next to each
    // edit and across the list before anything moves (patchCheckPlaces): an edit elsewhere still gets past.
    for (const PatchCheck &check : patchCheckPlaces(patch)) {
        metadb_handle_ptr now;
        if (!manager->playlist_get_item_handle(now, index, check.now) || now != old[check.before]) {
            *outcome = PatchOutcome::Mismatch;
            return snapshotAt(index);
        }
    }
    const uint64_t *oldHashes = before->hashesToCopyFrom();
    metadb_handle_list handles;
    handles.set_size(patch.newCount);
    // The hashes worked out for the tracks kept go with them, so the span's fingerprint reads them (E1).
    uint64_t *hashes = oldHashes && patch.newCount > 0 ? static_cast<uint64_t *>(std::calloc(patch.newCount, sizeof(uint64_t)))
                                                       : nullptr;
    std::vector<IndexRange> taken;
    size_t at = 0;
    for (const TrackPatch::Run &run : patch.runs) {
        if (run.kept) {
            // A move leaves nothing in old and counts no reference.
            for (size_t i = 0; i < run.count; i++) handles[at + i] = std::move(old[run.from + i]);
            if (hashes) std::memcpy(hashes + at, oldHashes + run.from, run.count * sizeof(uint64_t));
        } else {
            taken.push_back({at, at + run.count});
        }
        at += run.count;
    }
    size_t read = 0;
    if (!taken.empty()) {
        manager->playlist_enum_items(index, [&](size_t i, const metadb_handle_ptr &handle, bool) {
            if (i < patch.newCount) {
                handles[i] = handle;
                read++;
            }
            return true;
        }, TakenPlaces(std::move(taken)));
    }
    previous.reset();
    if (at != patch.newCount || read != patch.taken()) {
        std::free(hashes);
        return snapshotAt(index);
    }
#if defined(DEBUG)
    // The whole list, against what was made of it: a patch that doesn't hold is a flush that missed an edit.
    {
        metadb_handle_list whole;
        manager->playlist_get_all_items(index, whole);
        bool same = whole.get_count() == handles.get_count();
        for (size_t i = 0; same && i < whole.get_count(); i++) same = whole[i] == handles[i];
        if (!same) {
            FB2K_console_formatter() << "[SimPlaylist] A patched list differs from the playlist: an edit no flush brought";
            std::free(hashes);
            return std::make_shared<SdkTrackList>(std::move(whole), false);
        }
    }
#endif
    *outcome = PatchOutcome::Patched;
    return std::make_shared<SdkTrackList>(std::move(handles), false, hashes);
}

std::optional<size_t> SdkPlaylistHost::focusItem(const PlaylistRef &ref) {
    const t_size index = indexOf(ref);
    if (index == SIZE_MAX) return std::nullopt;
    const t_size focus = playlist_manager::get()->playlist_get_focus_item(index);
    if (focus == SIZE_MAX) return std::nullopt;
    return (size_t)focus;
}

t_size SdkPlaylistHost::indexOf(const PlaylistRef &ref) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return SIZE_MAX;
    const size_t index = manager->find_playlist_by_guid(ref.toGuid<GUID>());
    return index < manager->get_playlist_count() ? index : SIZE_MAX;
}

std::optional<PlaylistRef> SdkPlaylistHost::refAt(t_size index) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return std::nullopt;
    if (index >= manager->get_playlist_count()) return std::nullopt;
    return PlaylistRef::fromGuid(manager->playlist_get_guid(index));
}

}  // namespace simplaylist
