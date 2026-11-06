//
//  SdkPlaylistHost.h
//  foo_simplaylist_mac
//
//  PlaylistHost on playlist_manager. The GUID calls are playlist_manager_v5 (since 2.0). Without
//  it no playlist has a ref, so nothing exists and nothing is active.
//

#pragma once

#include "../fb2k_sdk.h"
#include "../Core/PlaylistHost.h"

namespace simplaylist {

class SdkPlaylistHost final : public PlaylistHost {
public:
    std::optional<PlaylistRef> activePlaylist() override;
    bool exists(const PlaylistRef &ref) override;
    size_t itemCount(const PlaylistRef &ref) override;
    // Keeps its handles until the last owner lets go. A worker that owns one needs its place in
    // the shutdown gate first (GateHeld, ShutdownGate.h).
    TrackListPtr snapshot(const PlaylistRef &ref) override;
    std::optional<size_t> focusItem(const PlaylistRef &ref) override;

    // For the calls that still go by number, until phase 4 moves them behind this class. A number
    // is only good until the set of playlists next changes, so look it up where it's used.
    // SIZE_MAX when the playlist is gone.
    t_size indexOf(const PlaylistRef &ref);
    // Null when there's no playlist at that number, SIZE_MAX included.
    std::optional<PlaylistRef> refAt(t_size index);
};

}  // namespace simplaylist
