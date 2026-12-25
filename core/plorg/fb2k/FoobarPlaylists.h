//
//  FoobarPlaylists.h
//  foo_plorg
//
//  foobar2000's playlists for the tree. Main thread only.
//

#pragma once

#include "plorg/PlaylistTree.h"

JL_COMPONENT_BEGIN(plorg)

std::shared_ptr<PlaylistHost> makeFoobarPlaylists();

JL_COMPONENT_END
