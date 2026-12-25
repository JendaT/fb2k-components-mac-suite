//
//  PlayerApi.h
//
//  The player routes of the HTTP API: what they ask the player to do, and
//  their replies as JSON.
//

#pragma once

#include "remote/HttpRequest.h"
#include "remote/Player.h"
#include "remote/RemoteApi.h"

#include "common/Base.h"
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(remote)

// Runs the route and returns the response: playlist data for the playlist
// reads, otherwise the player state after the command, or a 4xx for bad
// arguments (409 when play_item's playlist changed under the client).
// Main thread only.
Response execute(Route route, const Request& request, Player& player);

// A name or tag as the replies show it: empty when it is not UTF-8, without a
// byte order mark in front. A lone 0xA9 (the Latin-1 copyright sign) becomes U+FFFD.
std::string replyText(std::string_view text);

JL_COMPONENT_END
