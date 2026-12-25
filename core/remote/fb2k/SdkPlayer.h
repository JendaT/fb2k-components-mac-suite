//
//  SdkPlayer.h
//
//  The player of the remote over playback_control and playlist_manager.
//

#pragma once

#include "remote/Player.h"
#include <memory>

JL_COMPONENT_BEGIN(remote)

std::unique_ptr<Player> makeSdkPlayer();

JL_COMPONENT_END
