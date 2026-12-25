//
//  SdkPlaylists.h
//  foo_jl_shell
//

#pragma once

#include "shell/ActivePlaylistWatch.h"

JL_COMPONENT_BEGIN(shell)

/// The one watch of every shell, on playlist_manager.
ActivePlaylistWatch& activePlaylistWatch();

JL_COMPONENT_END
