//
//  SdkPlaylistHost.h
//  foo_simplaylist_mac
//
//  The playlist host of core/simplaylist/fb2k/SdkPlaylists.h as the component's panels and callbacks take it: with the
//  process's gate and sorts, the notes of SimPlaylistCallbackManager, Finder's order for an import, and SimPlaylist's play
//  router (Integration/PlayRouterService.h).
//

#pragma once

#include "../fb2k_sdk.h"
#include "simplaylist/fb2k/SdkPlaylists.h"
#include "../Core/CoreNames.h"

namespace simplaylist {

// on_quit, right after the shutdown gate closes (p9-design N3): SortJobs::stopForQuit, as AlbumArtCache's
// stopLoadsForHostShutdown aborts its loads. Main thread.
void stopHeaderSortsForQuit();

class SdkPlaylistHost final : public SdkPlaylists {
public:
    SdkPlaylistHost();
    // The router's cached mode.
    bool browsingOn() override;

private:
    PlaylistRole roleAt(t_size index) override;
    bool playFromBrowserAt(t_size index, size_t item) override;
    void queueTracksAt(t_size index, const std::vector<size_t> &positions) override;
    bool showAt(t_size index, const std::vector<size_t> &positions) override;
#if SIMPLAYLIST_PROBE
    // K2: the sandbox never starts playback, so an armed probe build records these two and doesn't make them.
    void playDefault(t_size index, size_t item) override;
    void playOrPause() override;
#endif
};

}  // namespace simplaylist
