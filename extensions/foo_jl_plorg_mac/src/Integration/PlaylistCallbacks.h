//
//  PlaylistCallbacks.h
//  foo_plorg_mac
//
//  The one PlaylistRoles and PlaylistWatch of the component, over the tree
//  that all panels share. foobar2000's callbacks reach them by themselves.
//

#pragma once

#include "../fb2k_sdk.h"
#include "plorg/fb2k/PlaylistCallbacks.h"

// Main thread only.
JL_HIDDEN jl::plorg::PlaylistRoles &sharedPlaylistRoles();
JL_HIDDEN jl::plorg::PlaylistWatch &sharedPlaylistWatch();
