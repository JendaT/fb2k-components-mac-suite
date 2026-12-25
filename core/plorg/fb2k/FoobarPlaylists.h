//
//  FoobarPlaylists.h
//  foo_plorg
//
//  foobar2000's playlists and their tracks for the organizer. Main thread only.
//

#pragma once

#include "plorg/Organizer.h"
#include "plorg/PlaylistWatch.h"

#include <functional>
#include <memory>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct FoobarPlaylistsOptions {
    std::shared_ptr<Log> log;  // needed for importing tracks only
    // Paths through the link, see OrganizerHost::stored(). None: as they are.
    std::function<std::vector<std::string>(const std::vector<std::string> &)> stored = nullptr;
    // A drop has arrived in the playlist of this name.
    std::function<void(const std::string &name)> dropArrived = nullptr;
};
std::shared_ptr<OrganizerHost> makeFoobarPlaylists(FoobarPlaylistsOptions options = {});
std::shared_ptr<PlaylistIds> makePlaylistIds();
std::shared_ptr<PlaylistPlayer> makePlaylistPlayer();

JL_COMPONENT_END
