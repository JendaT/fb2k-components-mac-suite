//
//  PlaylistNotesService.cpp
//  foo_simplaylist_mac
//
//  See PlaylistNotesService.h.
//

#include "PlaylistNotesService.h"

#include "SDKGuard.h"
#include "SdkPlaylists.h"

#include <cstring>
#include <stdexcept>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The playlist property that holds the notes. Fixed for good: another GUID would lose every note.
// {79535678-C91C-4BCA-ACB1-2C029BAA3AC2}
constexpr GUID kNotesProperty = {0x79535678, 0xc91c, 0x4bca, {0xac, 0xb1, 0x2c, 0x02, 0x9b, 0xaa, 0x3a, 0xc2}};

// The playlist holds each handle, and a handle its path, so a path outlives the handle's local reference.
class PlaylistTracks final : public NoteTracks {
public:
    explicit PlaylistTracks(t_size playlist)
        : m_playlist(playlist),
          m_count(playlist == SIZE_MAX ? 0 : playlist_manager::get()->playlist_get_item_count(playlist)) {}
    size_t count() const override { return m_count; }
    TrackAt at(size_t i) const override {
        metadb_handle_ptr track;
        if (!playlist_manager::get()->playlist_get_item_handle(track, m_playlist, i) || !track.is_valid()) return {};
        return {track->get_path(), track->get_subsong_index()};
    }

private:
    const t_size m_playlist;
    const size_t m_count;
};

t_size indexOrThrow(const PlaylistRef &ref) {
    const t_size playlist = playlistIndexOf(ref);
    if (playlist == SIZE_MAX) throw std::runtime_error("the playlist is gone");
    return playlist;
}

}  // namespace

bool PlaylistNotesService::exists(const PlaylistRef &ref) { return playlistIndexOf(ref) != SIZE_MAX; }

std::unique_ptr<NoteTracks> PlaylistNotesService::tracks(const PlaylistRef &ref) {
    return std::make_unique<PlaylistTracks>(playlistIndexOf(ref));
}

bool PlaylistNotesService::hasProperty(const PlaylistRef &ref) {
    const t_size playlist = playlistIndexOf(ref);
    return playlist != SIZE_MAX && playlist_manager_v2::get()->playlist_have_property(playlist, kNotesProperty);
}

std::string PlaylistNotesService::readProperty(const PlaylistRef &ref) {
    pfc::array_t<uint8_t> bytes;
    if (!playlist_manager_v2::get()->playlist_get_property(indexOrThrow(ref), kNotesProperty, bytes)) return {};
    return std::string((const char *)bytes.get_ptr(), bytes.get_size());
}

void PlaylistNotesService::writeProperty(const PlaylistRef &ref, const std::string &bytes) {
    pfc::array_t<uint8_t> data;
    data.set_size(bytes.size());
    std::memcpy(data.get_ptr(), bytes.data(), bytes.size());
    playlist_manager_v2::get()->playlist_set_property(indexOrThrow(ref), kNotesProperty, data);
}

void PlaylistNotesService::removeProperty(const PlaylistRef &ref) {
    playlist_manager_v2::get()->playlist_remove_property(indexOrThrow(ref), kNotesProperty);
}

void PlaylistNotesService::later(double seconds, std::function<void()> work) {
    Task task = [work = std::move(work)] { runGuarded("Playlist notes", work); };
    if (seconds <= 0) m_executor.postMain(std::move(task));
    else m_delayed = m_executor.after(Millis((Millis::rep)(seconds * 1000)), std::move(task));
}

void PlaylistNotesService::log(const std::string &line) { FB2K_console_formatter() << "[SimPlaylist] " << line.c_str(); }

void PlaylistNotesService::itemsAdded(t_size playlist, t_size base, t_size count) {
    runGuarded("Notes after an add", [&] {
        if (const auto ref = playlistRefAt(playlist)) m_store.itemsAdded(*ref, base, count);
    });
}

void PlaylistNotesService::itemsRemoved(t_size playlist, const bit_array &mask, t_size oldCount) {
    runGuarded("Notes after a remove", [&] {
        if (const auto ref = playlistRefAt(playlist)) {
            m_store.itemsRemoved(*ref, [&mask](size_t i) { return mask.get(i); }, oldCount);
        }
    });
}

void PlaylistNotesService::itemsReordered(t_size playlist, const t_size *order, t_size count) {
    runGuarded("Notes after a reorder", [&] {
        if (const auto ref = playlistRefAt(playlist)) m_store.itemsReordered(*ref, order, count);
    });
}

void PlaylistNotesService::itemsReplaced(t_size playlist, const bit_array &mask) {
    runGuarded("Notes after a replace", [&] {
        if (const auto ref = playlistRefAt(playlist)) {
            m_store.itemsReplaced(*ref, [&mask](size_t i) { return mask.get(i); });
        }
    });
}

void PlaylistNotesService::playlistsRemoved() {
    runGuarded("Notes of removed playlists", [&] { m_store.playlistsRemoved(); });
}

void PlaylistNotesService::flushForQuit() {
    runGuarded("Saving notes", [&] { m_store.flushForQuit(); });
}

JL_COMPONENT_END
