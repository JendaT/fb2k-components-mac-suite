//
//  SdkPlaylistHost.mm
//  foo_simplaylist_mac
//
//  See SdkPlaylistHost.h.
//

#include "SdkPlaylistHost.h"

#import "PlaylistCallbacks.h"

#include <algorithm>
#include <unordered_set>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

class SdkTrackList final : public TrackList {
public:
    // notesPending: taken while something noted waited for its flush (SimPlaylistCallbackManager::changesPending).
    SdkTrackList(metadb_handle_list &&handles, bool notesPending)
        : m_handles(std::move(handles)), m_notesPending(notesPending) {}

    size_t count() const override { return m_handles.get_count(); }

    // The location lives on the handle. It's no metadb read, so this is safe to walk on main.
    uint64_t locationHash(size_t i) const override {
        const playable_location &location = m_handles[i]->get_location();
        return hashTrackLocation(location.get_path(), location.get_subsong());
    }

    const metadb_handle_list &handles() const { return m_handles; }
    bool notesPending() const { return m_notesPending; }
    // For snapshotPatched, on a list nothing else holds: what it moves out it leaves empty.
    metadb_handle_list &handlesToMoveFrom() { return m_handles; }

private:
    // Not const, as snapshotPatched moves from a list it holds the only reference to. Every list is made non-const
    // (std::make_shared<SdkTrackList>), so that's defined; to everyone else it's a const TrackList.
    metadb_handle_list m_handles;
    const bool m_notesPending;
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
                                              bool *patched) {
    *patched = false;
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
    metadb_handle_list handles;
    handles.set_size(patch.newCount);
    std::vector<IndexRange> taken;
    size_t at = 0;
    for (const TrackPatch::Run &run : patch.runs) {
        if (run.kept) {
            // A move leaves nothing in old and counts no reference.
            for (size_t i = 0; i < run.count; i++) handles[at + i] = std::move(old[run.from + i]);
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
    if (at != patch.newCount || read != patch.taken()) return snapshotAt(index);
#if defined(DEBUG)
    // The whole list, against what was made of it: a patch that doesn't hold is a flush that missed an edit.
    {
        metadb_handle_list whole;
        manager->playlist_get_all_items(index, whole);
        bool same = whole.get_count() == handles.get_count();
        for (size_t i = 0; same && i < whole.get_count(); i++) same = whole[i] == handles[i];
        if (!same) {
            FB2K_console_formatter() << "[SimPlaylist] A patched list differs from the playlist: an edit no flush brought";
            return std::make_shared<SdkTrackList>(std::move(whole), false);
        }
    }
#endif
    *patched = true;
    return std::make_shared<SdkTrackList>(std::move(handles), false);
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
