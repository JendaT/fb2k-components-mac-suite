//
//  SdkPlaylistHost.mm
//  foo_simplaylist_mac
//
//  See SdkPlaylistHost.h.
//

#include "SdkPlaylistHost.h"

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

private:
    const metadb_handle_list m_handles;
};

// The same over a list someone else owns, for as long as a call lasts.
class HandleListView final : public TrackList {
public:
    explicit HandleListView(const metadb_handle_list &handles) : m_handles(handles) {}

    size_t count() const override { return m_handles.get_count(); }

    uint64_t locationHash(size_t i) const override {
        const playable_location &location = m_handles[i]->get_location();
        return hashTrackLocation(location.get_path(), location.get_subsong());
    }

private:
    const metadb_handle_list &m_handles;
};

}  // namespace

uint64_t fingerprintOfHandles(NSArray<NSNumber *> *groupStarts, size_t itemCount, const metadb_handle_list &handles) {
    return layoutFingerprint(groupStarts, itemCount, HandleListView(handles));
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
