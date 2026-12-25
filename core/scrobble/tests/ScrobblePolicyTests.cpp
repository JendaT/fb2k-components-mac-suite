//
//  ScrobblePolicyTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for ScrobblePolicy (error action + backoff).
//

#include "scrobble/ScrobblePolicy.h"

#include "common/tests/Check.h"

using namespace jl::scrobble;

// ScrobblePolicy: error code -> action
TEST(policy_actions) {
    // invalid session -> reauth
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorInvalidSessionKey), ScrobbleErrorActionReauth);
    // auth failed -> reauth
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorAuthenticationFailed), ScrobbleErrorActionReauth);
    // token expired -> reauth
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorTokenExpired), ScrobbleErrorActionReauth);
    // suspended key -> suspend
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorSuspendedApiKey), ScrobbleErrorActionSuspend);
    // invalid key -> suspend
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorInvalidApiKey), ScrobbleErrorActionSuspend);
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorServiceOffline), ScrobbleErrorActionRetry);  // offline -> retry
    // rate limit -> retry
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorRateLimitExceeded), ScrobbleErrorActionRetry);
    // operation failed -> retry
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorOperationFailed), ScrobbleErrorActionRetry);
    // unavailable -> retry
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorServiceUnavailable), ScrobbleErrorActionRetry);
    // bad params -> drop
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorInvalidParameters), ScrobbleErrorActionDrop);
    CHECK_EQ(ScrobbleActionForErrorCode(LastFmErrorInvalidMethod), ScrobbleErrorActionDrop);  // bad method -> drop
}

// ScrobblePolicy: backoff doubles, capped at 5 minutes
TEST(policy_backoff) {
    double b = kScrobbleInitialBackoff;
    CHECK_EQ(b, 5.0);  // initial 5s
    b = ScrobbleNextBackoff(b);
    CHECK_EQ(b, 10.0);  // 5 -> 10
    b = ScrobbleNextBackoff(b);
    CHECK_EQ(b, 20.0);  // 10 -> 20
    for (int i = 0; i < 10; i++) b = ScrobbleNextBackoff(b);
    CHECK_EQ(b, 300.0);  // capped at 300s
    CHECK_EQ(ScrobbleNextBackoff(300.0), 300.0);  // stays at cap
}

// Only Last.fm's own rejections may drop a scrobble: offline, a timeout or a reply that isn't JSON says nothing about it
TEST(policy_foreign_codes) {
    using Source = ApiError::Source;
    CHECK_EQ(ScrobbleActionForError({Source::Network, -1009, ""}), ScrobbleErrorActionRetry);
    CHECK_EQ(ScrobbleActionForError({Source::Network, 0, ""}), ScrobbleErrorActionRetry);
    CHECK_EQ(ScrobbleActionForError({Source::Reply, 3840, ""}), ScrobbleErrorActionRetry);
    // Numbers that Last.fm uses too
    for (const int code : {4, 6, 9, 10}) {
        CHECK_EQ(ScrobbleActionForError({Source::Network, code, ""}), ScrobbleErrorActionRetry);
        CHECK_EQ(ScrobbleActionForError({Source::Reply, code, ""}), ScrobbleErrorActionRetry);
    }
    CHECK_EQ(ScrobbleActionForError(lastFmError(LastFmErrorInvalidParameters, "")), ScrobbleErrorActionDrop);
    CHECK_EQ(ScrobbleActionForError(lastFmError(LastFmErrorInvalidSessionKey, "")), ScrobbleErrorActionReauth);
}
