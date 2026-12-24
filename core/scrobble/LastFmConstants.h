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
static const char* const kBaseUrl = "https://ws.audioscrobbler.com/2.0/";
static const char* const kAuthUrl = "https://www.last.fm/api/auth/";

// API methods
static const char* const kMethodGetToken = "auth.getToken";
static const char* const kMethodGetSession = "auth.getSession";
static const char* const kMethodScrobble = "track.scrobble";
static const char* const kMethodNowPlaying = "track.updateNowPlaying";
static const char* const kMethodGetUserInfo = "user.getInfo";
static const char* const kMethodGetTopAlbums = "user.getTopAlbums";
static const char* const kMethodGetTopArtists = "user.getTopArtists";
static const char* const kMethodGetTopTracks = "user.getTopTracks";
static const char* const kMethodGetRecentTracks = "user.getRecentTracks";
static const char* const kMethodGetAlbumInfo = "album.getInfo";
static const char* const kMethodGetTrackInfo = "track.getInfo";

// Timing constants
static const double kAuthPollInterval = 3.0;      // Poll for approval every 3s
static const double kAuthTimeout = 600.0;         // 10 minute auth timeout
static const double kRequestTimeout = 30.0;       // HTTP request timeout

// Rate limiting (token bucket)
static const double kTokensPerSecond = 5.0;
static const int kBurstCapacity = 750;            // 5min * 5tps / 2

// Batch limits
static const int kMaxScrobblesPerBatch = 50;      // Last.fm limit

} // namespace LastFm
JL_COMPONENT_END
