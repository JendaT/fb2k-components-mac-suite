//
//  HTTPResponsePolicy.h
//
//  Pure HTTP status -> action/error mapping for Tidal API responses. The API
//  client applies the decisions (token refresh, rate-limiter bookkeeping,
//  body parsing).
//

#pragma once

#include "tidal/TidalErrors.h"

JL_COMPONENT_BEGIN(tidal)

enum class HTTPAction {
    Success,      // 200/201/204: parse body (204/empty -> {})
    RetryAuth,    // 401 on first attempt: refresh token, retry once
    RateLimited,  // 429: fail rate-limited (see retryAfterSeconds)
    Fail,         // fail with errorCode/message
};

struct HTTPDecision {
    HTTPAction action = HTTPAction::Success;
    ErrorCode errorCode = ErrorCode::Internal;  // valid for Fail
    std::string message;                        // valid for Fail, never empty there
    /// Valid for RateLimited: seconds parsed from the Retry-After header
    /// (clamped to >= 1), or -1 when the header was absent and the caller
    /// should use its own backoff.
    double retryAfterSeconds = 0;
};

/// Total attempts for one logical request (initial try plus two retries),
/// matching the TIDAL Player spec's 3 attempts at 500/1000/2000 ms.
inline constexpr std::int64_t kMaxRequestAttempts = 3;

/// Longest server-requested Retry-After this client will actually wait.
/// A decoder thread is blocked on these; beyond this the honest answer is
/// to fail and let the user retry.
inline constexpr double kMaxRetryAfterSeconds = 8.0;

/// What TIDAL's error body says: the numeric `subStatus` field (0 when
/// absent) and the server's own explanation (empty when absent).
struct HTTPErrorBody {
    std::int64_t subStatus = 0;
    std::string userMessage;
};

/// Map a response status to an action. retryAfterHeader is the raw
/// Retry-After value, empty when absent (RFC 6585); isRetry indicates the
/// request already went through one 401-triggered refresh.
///
/// A 403 is not automatically "subscription required": it is also how TIDAL
/// answers a geo-block, a quota, and a forbidden playlist mutation. Only the
/// subscription sub-status should reach the quality cascade -- the rest must
/// propagate at once, with the server's message, instead of costing five
/// playbackinfo requests down the tiers.
HTTPDecision decideResponse(std::int64_t statusCode, std::string_view retryAfterHeader, bool isRetry,
                            const HTTPErrorBody& body = {});

/// Whether a failed attempt is worth repeating.
///
/// Only transient causes qualify -- a transport error, 429 or 5xx -- and only
/// for idempotent methods: re-sending a POST could add the same favorite or
/// playlist twice. 4xx is a verdict, not a hiccup, and is never retried.
/// `attempt` is 0-based; the last permitted attempt returns false.
bool shouldRetry(std::string_view method, std::int64_t attempt, bool transportFailed, std::int64_t statusCode);

/// Backoff before the next attempt: 500/1000/2000 ms, overridden by the
/// server's Retry-After when it gave one (clamped to kMaxRetryAfterSeconds).
/// `retryAfterSeconds` < 0 means no header.
double retryDelay(std::int64_t attempt, double retryAfterSeconds);

JL_COMPONENT_END
