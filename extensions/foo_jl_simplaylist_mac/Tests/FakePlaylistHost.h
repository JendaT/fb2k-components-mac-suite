//
//  FakePlaylistHost.h
//  foo_simplaylist_mac
//
//  A playlist manager with no SDK, for tests of what goes through PlaylistHost. It has a real
//  set of playlists whose numbers shift, GUIDs that are never reused, and the events the host
//  would fire.
//
//  Mutators change state at once and queue events. pump() delivers them, which is the hop to
//  main: PlaylistCallbacks.mm hands every host callback to the main queue, so a handler always
//  sees the state after the whole mutation, whichever event it is handling. The order is the
//  SDK's: remove_playlist_switch removes and then activates (playlist.cpp), and a created
//  playlist exists before anything can activate it. Item events fire for the active playlist
//  only, as playlist_callback_single does.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a binary of it.
//

#pragma once

#include "../src/Core/PlaylistHost.h"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist_test {

struct FakeTrack {
    std::string path;
    std::string header;
    std::string subgroup;
    double length = 0;
    uint32_t subsong = 0;
};

class FakeTrackList final : public simplaylist::TrackList {
public:
    explicit FakeTrackList(std::vector<FakeTrack> tracks) : m_tracks(std::move(tracks)) {}

    size_t count() const override { return m_tracks.size(); }
    uint64_t locationHash(size_t i) const override {
        return simplaylist::hashTrackLocation(m_tracks[i].path.c_str(), m_tracks[i].subsong);
    }

    const FakeTrack &track(size_t i) const { return m_tracks[i]; }

private:
    const std::vector<FakeTrack> m_tracks;
};

enum class FakeEvent {
    PlaylistCreated,
    PlaylistsRemoved,
    PlaylistsReordered,
    PlaylistRenamed,
    PlaylistSwitched,
    ItemsAdded,
    ItemsRemoved,
    ItemsReordered,
    ItemsModified,
};

inline const char *fakeEventName(FakeEvent event) {
    switch (event) {
        case FakeEvent::PlaylistCreated: return "created";
        case FakeEvent::PlaylistsRemoved: return "removed";
        case FakeEvent::PlaylistsReordered: return "reordered";
        case FakeEvent::PlaylistRenamed: return "renamed";
        case FakeEvent::PlaylistSwitched: return "switched";
        case FakeEvent::ItemsAdded: return "items_added";
        case FakeEvent::ItemsRemoved: return "items_removed";
        case FakeEvent::ItemsReordered: return "items_reordered";
        case FakeEvent::ItemsModified: return "items_modified";
    }
    return "?";
}

class FakePlaylistHost final : public simplaylist::PlaylistHost {
public:
    static constexpr size_t kAtEnd = SIZE_MAX;

    // --- PlaylistHost ---

    std::optional<simplaylist::PlaylistRef> activePlaylist() override { return m_active; }
    bool exists(const simplaylist::PlaylistRef &ref) override { return find(ref) != nullptr; }
    size_t itemCount(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->tracks.size() : 0;
    }
    simplaylist::TrackListPtr snapshot(const simplaylist::PlaylistRef &ref) override { return fakeSnapshot(ref); }
    std::optional<size_t> focusItem(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->focus : std::nullopt;
    }

    // --- Reads the host's interface doesn't have ---

    std::shared_ptr<const FakeTrackList> fakeSnapshot(const simplaylist::PlaylistRef &ref) {
        const Playlist *playlist = find(ref);
        return playlist ? std::make_shared<const FakeTrackList>(playlist->tracks) : nullptr;
    }
    // The number the host knows it by right now. SIZE_MAX when gone.
    size_t indexOf(const simplaylist::PlaylistRef &ref) const {
        for (size_t i = 0; i < m_playlists.size(); i++) {
            if (m_playlists[i].ref == ref) return i;
        }
        return SIZE_MAX;
    }
    std::string nameOf(const simplaylist::PlaylistRef &ref) const {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->name : std::string();
    }
    size_t playlistCount() const { return m_playlists.size(); }

    // --- Playlists ---

    // create_playlist. A new GUID every time, whatever the name: duplicates and recycler restores
    // get new ones on the real host too.
    simplaylist::PlaylistRef createPlaylist(const std::string &name, std::vector<FakeTrack> tracks = {},
                                            size_t at = kAtEnd) {
        Playlist playlist{nextRef(), name, std::move(tracks), std::nullopt};
        const simplaylist::PlaylistRef ref = playlist.ref;
        const size_t index = std::min(at, m_playlists.size());
        m_playlists.insert(m_playlists.begin() + (std::ptrdiff_t)index, std::move(playlist));
        m_events.push_back(FakeEvent::PlaylistCreated);
        return ref;
    }

    // set_active_playlist. Nothing happens if it's already active.
    void activate(const std::optional<simplaylist::PlaylistRef> &ref) {
        if (ref == m_active) return;
        if (ref && !exists(*ref)) return;
        m_active = ref;
        m_events.push_back(FakeEvent::PlaylistSwitched);
    }

    // remove_playlist: removing the active one leaves none active.
    void removePlaylist(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        if (index == SIZE_MAX) return;
        m_playlists.erase(m_playlists.begin() + (std::ptrdiff_t)index);
        m_events.push_back(FakeEvent::PlaylistsRemoved);
        if (m_active == ref) activate(std::nullopt);
    }

    // remove_playlist_switch, as the SDK's helper does it: remove, then activate what took its
    // number, or the new last one.
    void removePlaylistSwitch(const simplaylist::PlaylistRef &ref) {
        const bool wasActive = (m_active == ref);
        const size_t index = indexOf(ref);
        removePlaylist(ref);
        if (wasActive && !m_playlists.empty()) {
            activate(m_playlists[std::min(index, m_playlists.size() - 1)].ref);
        }
    }

    void movePlaylist(const simplaylist::PlaylistRef &ref, size_t to) {
        const size_t from = indexOf(ref);
        if (from == SIZE_MAX) return;
        Playlist playlist = std::move(m_playlists[from]);
        m_playlists.erase(m_playlists.begin() + (std::ptrdiff_t)from);
        m_playlists.insert(m_playlists.begin() + (std::ptrdiff_t)std::min(to, m_playlists.size()), std::move(playlist));
        m_events.push_back(FakeEvent::PlaylistsReordered);
    }

    void renamePlaylist(const simplaylist::PlaylistRef &ref, const std::string &name) {
        if (Playlist *playlist = find(ref)) {
            playlist->name = name;
            m_events.push_back(FakeEvent::PlaylistRenamed);
        }
    }

    // --- Items ---

    void insertTracks(const simplaylist::PlaylistRef &ref, size_t at, const std::vector<FakeTrack> &tracks) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        const size_t index = std::min(at, playlist->tracks.size());
        playlist->tracks.insert(playlist->tracks.begin() + (std::ptrdiff_t)index, tracks.begin(), tracks.end());
        itemEvent(ref, FakeEvent::ItemsAdded);
    }

    void removeTracks(const simplaylist::PlaylistRef &ref, size_t begin, size_t end) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        end = std::min(end, playlist->tracks.size());
        if (begin >= end) return;
        playlist->tracks.erase(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                               playlist->tracks.begin() + (std::ptrdiff_t)end);
        if (playlist->focus && *playlist->focus >= playlist->tracks.size()) playlist->focus = std::nullopt;
        itemEvent(ref, FakeEvent::ItemsRemoved);
    }

    // Moves [begin, end) to before position to, counted after they've been taken out.
    void moveTracks(const simplaylist::PlaylistRef &ref, size_t begin, size_t end, size_t to) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        std::vector<FakeTrack> moved(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                                     playlist->tracks.begin() + (std::ptrdiff_t)end);
        playlist->tracks.erase(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                               playlist->tracks.begin() + (std::ptrdiff_t)end);
        playlist->tracks.insert(playlist->tracks.begin() + (std::ptrdiff_t)to, moved.begin(), moved.end());
        itemEvent(ref, FakeEvent::ItemsReordered);
    }

    void setFocus(const simplaylist::PlaylistRef &ref, std::optional<size_t> focus) {
        if (Playlist *playlist = find(ref)) playlist->focus = focus;
    }

    // --- Events ---

    bool hasPendingEvents() const { return !m_events.empty(); }

    // Delivers what's queued, in order, including what a handler's own mutations queue. Returns
    // how many went out.
    size_t pump(const std::function<void(FakeEvent)> &deliver) {
        size_t delivered = 0;
        while (!m_events.empty()) {
            const FakeEvent event = m_events.front();
            m_events.erase(m_events.begin());
            delivered++;
            deliver(event);
        }
        return delivered;
    }

private:
    struct Playlist {
        simplaylist::PlaylistRef ref;
        std::string name;
        std::vector<FakeTrack> tracks;
        std::optional<size_t> focus;
    };

    const Playlist *find(const simplaylist::PlaylistRef &ref) const {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }
    Playlist *find(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }

    void itemEvent(const simplaylist::PlaylistRef &ref, FakeEvent event) {
        if (m_active == ref) m_events.push_back(event);
    }

    // Spread over all 16 bytes, like a real GUID, so hashing them proves something.
    simplaylist::PlaylistRef nextRef() {
        simplaylist::PlaylistRef ref;
        for (uint8_t &byte : ref.bytes) {
            m_seed ^= m_seed << 13;
            m_seed ^= m_seed >> 7;
            m_seed ^= m_seed << 17;
            byte = (uint8_t)m_seed;
        }
        return ref;
    }

    std::vector<Playlist> m_playlists;
    std::optional<simplaylist::PlaylistRef> m_active;
    std::vector<FakeEvent> m_events;
    uint64_t m_seed = 0x9E3779B97F4A7C15ULL;
};

// N tracks: file "<prefix><i>", and a new group every groupSize tracks.
inline std::vector<FakeTrack> fakeAlbumTracks(size_t count, size_t groupSize, const std::string &prefix = "track") {
    std::vector<FakeTrack> tracks;
    tracks.reserve(count);
    for (size_t i = 0; i < count; i++) {
        FakeTrack track;
        track.path = "file://" + prefix + std::to_string(i);
        track.header = prefix + " album " + std::to_string(i / groupSize);
        track.length = 180;
        tracks.push_back(std::move(track));
    }
    return tracks;
}

}  // namespace simplaylist_test
