//
//  TidalPlaylistIdentity.h
//
//  A playlist across a wait, in which others may come, go and move
//

#pragma once

#include <SDK/foobar2000.h>
#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

struct PlaylistIdentity {
    GUID guid = pfc::guid_null;
    t_size index = SIZE_MAX;  // for a host without playlist GUIDs

    /// SIZE_MAX when the playlist is gone.
    t_size find() const {
        playlist_manager_v5::ptr v5;
        const t_size found = guid != pfc::guid_null && playlist_manager_v5::tryGet(v5) ? v5->find_playlist_by_guid(guid) : index;
        return found < playlist_manager::get()->get_playlist_count() ? found : SIZE_MAX;
    }
};

inline GUID playlistGuidOf(t_size index) {
    playlist_manager_v5::ptr v5;
    return playlist_manager_v5::tryGet(v5) ? v5->playlist_get_guid(index) : pfc::guid_null;
}

JL_COMPONENT_END
