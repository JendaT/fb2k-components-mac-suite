//
//  HTTPResponsePolicyTests.cpp
//
//  Unit tests for the HTTP status -> action/error mapping.
//

#include "tidal/HTTPResponsePolicy.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

static HTTPDecision decide(std::int64_t status) {
    return decideResponse(status, {}, false);
}

TEST(successStatuses) {
    CHECK(decide(200).action == HTTPAction::Success);  // 200 succeeds
    CHECK(decide(201).action == HTTPAction::Success);  // 201 succeeds
    CHECK(decide(204).action == HTTPAction::Success);  // 204 succeeds
}

TEST(rateLimiting) {
    HTTPDecision d = decideResponse(429, "5", false);
    CHECK(d.action == HTTPAction::RateLimited);  // 429 rate-limited
    CHECK(d.retryAfterSeconds == 5.0);  // Retry-After 5 parsed

    d = decideResponse(429, "0", false);
    CHECK(d.retryAfterSeconds == 1.0);  // Retry-After 0 clamps to 1s

    d = decideResponse(429, "garbage", false);
    CHECK(d.retryAfterSeconds == 1.0);  // unparsable Retry-After clamps to 1s

    d = decideResponse(429, {}, false);
    CHECK(d.retryAfterSeconds == -1);  // absent Retry-After -> caller backoff

    // isRetry does not change rate-limit handling
    d = decideResponse(429, "3", true);
    CHECK(d.action == HTTPAction::RateLimited);  // 429 rate-limited on retry too
}

TEST(authRetry) {
    HTTPDecision d = decideResponse(401, {}, false);
    CHECK(d.action == HTTPAction::RetryAuth);  // first 401 retries auth

    d = decideResponse(401, {}, true);
    CHECK(d.action == HTTPAction::Fail);  // second 401 fails
    CHECK(d.errorCode == ErrorCode::NotAuthenticated);  // second 401 -> not authenticated
    CHECK_EQ(d.message, "Authentication required");  // 401 message
}

TEST(errorStatuses) {
    HTTPDecision d = decide(403);
    CHECK(d.action == HTTPAction::Fail);  // 403 fails
    CHECK(d.errorCode == ErrorCode::SubscriptionRequired);  // 403 -> subscription required

    d = decide(404);
    CHECK(d.errorCode == ErrorCode::TrackNotFound);  // 404 -> track not found

    d = decide(500);
    CHECK(d.errorCode == ErrorCode::ServerError);  // 500 -> server error
    d = decide(503);
    CHECK(d.errorCode == ErrorCode::ServerError);  // 503 -> server error
    CHECK_EQ(d.message, "Server error: HTTP 503");  // 5xx message carries status

    d = decide(418);
    CHECK(d.errorCode == ErrorCode::InvalidResponse);  // 418 -> invalid response
    CHECK_EQ(d.message, "Unexpected status: HTTP 418");  // unexpected message carries status

    d = decide(302);
    CHECK(d.errorCode == ErrorCode::InvalidResponse);  // redirect -> invalid response
}

// Bounded transport retry: which failures repeat, and how long the caller waits.
TEST(retryPolicy) {
    // Transient causes on an idempotent method repeat.
    CHECK(shouldRetry("GET", 0, true, 0));  // network error retries
    CHECK(shouldRetry("GET", 0, false, 500));  // 500 retries
    CHECK(shouldRetry("GET", 0, false, 503));  // 503 retries
    CHECK(shouldRetry("GET", 0, false, 429));  // 429 retries
    CHECK(shouldRetry("HEAD", 0, true, 0));  // HEAD is idempotent too

    // Verdicts do not.
    CHECK(!shouldRetry("GET", 0, false, 401));  // 401 is handled by the refresh path, not retried here
    CHECK(!shouldRetry("GET", 0, false, 403));  // 403 never retries
    CHECK(!shouldRetry("GET", 0, false, 404));  // 404 never retries
    CHECK(!shouldRetry("GET", 0, false, 200));  // success never retries

    // A repeated mutation could add the same favorite twice.
    CHECK(!shouldRetry("POST", 0, true, 0));  // POST is not replayed
    CHECK(!shouldRetry("DELETE", 0, false, 500));  // DELETE is not replayed
    CHECK(!shouldRetry({}, 0, true, 0));  // a missing method is not assumed idempotent

    // The budget is finite.
    CHECK(shouldRetry("GET", kMaxRequestAttempts - 2, true, 0));  // second-to-last attempt may retry
    CHECK(!shouldRetry("GET", kMaxRequestAttempts - 1, true, 0));  // last attempt does not retry
    CHECK(!shouldRetry("GET", 99, true, 0));  // past the budget does not retry

    // Backoff ladder, and the server's own Retry-After when it sent one.
    CHECK_EQ(retryDelay(0, -1), 0.5);  // first backoff 500ms
    CHECK_EQ(retryDelay(1, -1), 1.0);  // second backoff 1s
    CHECK_EQ(retryDelay(2, -1), 2.0);  // third backoff 2s
    CHECK_EQ(retryDelay(0, 3), 3.0);  // Retry-After wins
    CHECK_EQ(retryDelay(0, 600), kMaxRetryAfterSeconds);  // absurd Retry-After is clamped, not obeyed
    CHECK(retryDelay(20, -1) <= kMaxRetryAfterSeconds);  // exponential ladder stays capped
}

// A 403 is also how TIDAL says "not in your country" and "quota exceeded".
// Only the subscription sub-statuses may reach the quality cascade.
TEST(forbiddenSubStatus) {
    HTTPDecision d = decideResponse(403, {}, false, {0, {}});
    CHECK(d.errorCode == ErrorCode::SubscriptionRequired);  // no subStatus keeps the historical reading

    d = decideResponse(403, {}, false, {4033, "Your subscription does not include this"});
    CHECK(d.errorCode == ErrorCode::SubscriptionRequired);  // 4033 is a subscription problem
    CHECK_EQ(d.message, "Your subscription does not include this");  // server message preferred

    d = decideResponse(403, {}, false, {4032, "Not available in your location"});
    CHECK(d.errorCode == ErrorCode::AccessDenied);  // geo-block is not a subscription problem
    CHECK_EQ(d.message, "Not available in your location");  // geo message surfaced

    d = decideResponse(403, {}, false, {4010, {}});
    CHECK(d.errorCode == ErrorCode::AccessDenied);  // quota is not a subscription problem
    CHECK(!d.message.empty());  // falls back to a message naming the subStatus

    // Unrelated statuses are unaffected by a sub-status being present.
    d = decideResponse(404, {}, false, {4032, "x"});
    CHECK(d.errorCode == ErrorCode::TrackNotFound);  // 404 unchanged
}
