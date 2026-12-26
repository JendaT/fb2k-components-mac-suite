//
//  TidalPlaylistHost.h
//
//  foobar2000's playlists for the playlist sync
//

#pragma once

#include "tidal/PlaylistHost.h"

JL_COMPONENT_BEGIN(tidal)

std::shared_ptr<PlaylistHost> makePlaylistHost();

JL_COMPONENT_END
