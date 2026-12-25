//
//  LastFmConstants.h
//  foo_scrobble_mac
//
//  Last.fm API constants
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(scrobble)
namespace LastFm {

// API endpoints
inline constexpr const char* kBaseUrl = "https://ws.audioscrobbler.com/2.0/";
inline constexpr const char* kAuthUrl = "https://www.last.fm/api/auth/";

// API methods
inline constexpr const char* kMethodGetToken = "auth.getToken";
inline constexpr const char* kMethodGetSession = "auth.getSession";
inline constexpr const char* kMethodScrobble = "track.scrobble";
inline constexpr const char* kMethodNowPlaying = "track.updateNowPlaying";
inline constexpr const char* kMethodGetUserInfo = "user.getInfo";
inline constexpr const char* kMethodGetTopAlbums = "user.getTopAlbums";
inline constexpr const char* kMethodGetTopArtists = "user.getTopArtists";
inline constexpr const char* kMethodGetTopTracks = "user.getTopTracks";
inline constexpr const char* kMethodGetRecentTracks = "user.getRecentTracks";
inline constexpr const char* kMethodGetAlbumInfo = "album.getInfo";
inline constexpr const char* kMethodGetTrackInfo = "track.getInfo";

// Timing constants
inline constexpr double kAuthPollInterval = 3.0;      // Poll for approval every 3s
inline constexpr double kAuthTimeout = 600.0;         // 10 minute auth timeout
inline constexpr double kRequestTimeout = 30.0;       // HTTP request timeout

// Rate limiting (token bucket)
inline constexpr double kTokensPerSecond = 5.0;
inline constexpr int kBurstCapacity = 750;            // 5min * 5tps / 2

// Batch limits
inline constexpr int kMaxScrobblesPerBatch = 50;      // Last.fm limit

} // namespace LastFm
JL_COMPONENT_END
