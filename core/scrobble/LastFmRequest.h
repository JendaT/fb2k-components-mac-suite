//
//  LastFmRequest.h
//  foo_jl_scrobble_mac
//
//  Request construction for the Last.fm API: signing, encoding, and
//  parameter assembly. The API secret and session key are passed in.
//

#pragma once

#include <map>

#include "scrobble/Track.h"

JL_COMPONENT_BEGIN(scrobble)
namespace LastFmRequest {

using Params = std::map<std::string, std::string>;  // the order is that of the signature

/// api_sig for a request: keys sorted alphabetically (excluding "format"
/// and "callback"), concatenated as key1value1key2value2...secret, MD5'd
std::string signature(const Params& params, std::string_view secret);

/// Percent-encodes for form bodies, "& = + #" included
std::string encode(std::string_view s);

/// application/x-www-form-urlencoded body
std::string formBody(const Params& params);

/// Parameters for track.updateNowPlaying (optional fields only when present)
Params nowPlaying(const Track& track, const std::string& sessionKey);

/// Parameters for track.scrobble with indexed artist[i]/track[i]/... keys.
/// Caller is responsible for capping the batch size.
Params scrobble(std::span<const Track> tracks, const std::string& sessionKey);

} // namespace LastFmRequest
JL_COMPONENT_END
