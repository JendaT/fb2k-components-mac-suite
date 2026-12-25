//
//  Session.h
//  foo_jl_scrobble_mac
//
//  A signed-in Last.fm account
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(scrobble)

struct Session {
    std::string key;                                // for authenticated API calls
    std::string username;
    bool isSubscriber = false;

    bool isValid() const { return !key.empty(); }
};

JL_COMPONENT_END
