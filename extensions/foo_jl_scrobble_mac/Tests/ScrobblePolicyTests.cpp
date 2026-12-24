//
//  ScrobblePolicyTests.cpp
//  foo_jl_scrobble_mac
//
//  Unit tests for ScrobblePolicy (error action + backoff).
//

#include "../src/Services/ScrobblePolicy.h"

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

// Codes that aren't Last.fm's, such as those of a lost connection (-1009) or a reply that isn't JSON (3840), drop the
// tracks like a permanent rejection.
TEST(policy_foreign_codes) {
    for (const int code : {-1001, -1005, -1009, 3840, 0, 1, 9999})
        CHECK_EQ(ScrobbleActionForErrorCode(static_cast<LastFmErrorCode>(code)), ScrobbleErrorActionDrop);
}
