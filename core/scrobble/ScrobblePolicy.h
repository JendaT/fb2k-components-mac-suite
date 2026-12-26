//
//  ScrobblePolicy.h
//  foo_jl_scrobble_mac
//
//  Pure submission-failure policy: maps a Last.fm error to the action the
//  Submitter must take, and owns the exponential backoff schedule. No state,
//  no singletons; unit-testable.
//

#pragma once

#include <algorithm>

#include "scrobble/ApiReply.h"

JL_COMPONENT_BEGIN(scrobble)

/// What the Submitter should do about a failed batch submission
enum ScrobbleErrorAction {
    ScrobbleErrorActionReauth,   // Session dead: sign out, requeue tracks
    ScrobbleErrorActionSuspend,  // API key rejected: stop calling, requeue tracks
    ScrobbleErrorActionRetry,    // Transient: requeue tracks, back off
    ScrobbleErrorActionDrop,     // Permanent rejection: discard tracks
};

// Exponential backoff schedule, in seconds
constexpr double kScrobbleInitialBackoff = 5.0;
constexpr double kScrobbleMaxBackoff = 300.0;  // 5 minutes
constexpr double kScrobbleBackoffMultiplier = 2.0;

inline ScrobbleErrorAction ScrobbleActionForErrorCode(LastFmErrorCode code) {
    if (LastFmErrorRequiresReauth(code)) return ScrobbleErrorActionReauth;
    if (LastFmErrorShouldSuspend(code)) return ScrobbleErrorActionSuspend;
    if (LastFmErrorIsRetriable(code)) return ScrobbleErrorActionRetry;
    return ScrobbleErrorActionDrop;
}

/// Only an answer from Last.fm itself can reject a scrobble. Everything else
/// (offline, timeout, a reply that isn't JSON) says nothing about the track.
inline ScrobbleErrorAction ScrobbleActionForError(const ApiError& error) {
    if (error.source != ApiError::Source::LastFm) return ScrobbleErrorActionRetry;
    return ScrobbleActionForErrorCode(static_cast<LastFmErrorCode>(error.code));
}

/// Next delay after a retriable failure: doubles, capped at 5 minutes
inline double ScrobbleNextBackoff(double current) {
    return std::min(current * kScrobbleBackoffMultiplier, kScrobbleMaxBackoff);
}
JL_COMPONENT_END
