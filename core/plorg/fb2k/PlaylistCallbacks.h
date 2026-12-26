//
//  PlaylistCallbacks.h
//  foo_plorg
//
//  foobar2000's callbacks for playlists and playback, and for the settings
//  that say which playlists are SimPlaylist's. Main thread only.
//

#pragma once

#include "plorg/PlaylistWatch.h"

#include <SDK/foobar2000.h>

#include <functional>
#include <string>

JL_COMPONENT_BEGIN(plorg)

using ReplacedItems = pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry>;

struct PlaylistListeners {
    PlaylistWatch &watch;
    // Playlist links. They are told inside of foobar2000's callback.
    std::function<void(size_t playlist)> edited;  // tracks came, went or moved
    std::function<void(size_t playlist, const ReplacedItems &items)> replaced;
    std::function<void(size_t playlist, const std::string &name)> renamed;  // before the watch
    std::function<void()> removed;
};
// Each platform defines this. Asked for with the first callback, which can come
// before the component's own start.
PlaylistListeners &playlistListeners();

// Follows the settings that roles needs, until the object goes. It has to go
// while foobar2000 still has its services. Logs if it can't.
class RoleKeysWatch {
public:
    RoleKeysWatch(PlaylistRoles &roles, Log &log);

private:
    std::vector<fb2k::objRef> notifies_;
};

JL_COMPONENT_END
