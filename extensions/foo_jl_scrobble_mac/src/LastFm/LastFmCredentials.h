//
//  LastFmCredentials.h
//  foo_jl_scrobble_mac
//
//  API credentials. Apart from LastFmConstants.h, which has to compile
//  where SecretConfig.h (not committed to git) doesn't exist.
//

#pragma once

#include "scrobble/LastFmConstants.h"
#ifndef LASTFM_API_KEY   // tests bring their own
#include "SecretConfig.h"
#endif

JL_COMPONENT_BEGIN(scrobble)
namespace LastFm {

static const char* const kApiKey = LASTFM_API_KEY;
static const char* const kApiSecret = LASTFM_API_SECRET;

} // namespace LastFm
JL_COMPONENT_END
