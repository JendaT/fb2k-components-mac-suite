//
//  SdkPlaylistHost.mm
//  foo_simplaylist_mac
//
//  See SdkPlaylistHost.h.
//

#include "SdkPlaylistHost.h"

#include <unordered_set>
#include <utility>

namespace simplaylist {

namespace {

class SdkTrackList final : public TrackList {
public:
    explicit SdkTrackList(metadb_handle_list &&handles) : m_handles(std::move(handles)) {}

    size_t count() const override { return m_handles.get_count(); }

    // The location lives on the handle. It's no metadb read, so this is safe to walk on main.
    uint64_t locationHash(size_t i) const override {
        const playable_location &location = m_handles[i]->get_location();
        return hashTrackLocation(location.get_path(), location.get_subsong());
    }

    const metadb_handle_list &handles() const { return m_handles; }

private:
    const metadb_handle_list m_handles;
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
    return std::make_shared<const SdkTrackList>(std::move(handles));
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
