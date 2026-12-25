#include "tidal/HTTPResponsePolicy.h"
#include "common/Numbers.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(tidal)
namespace {

// TIDAL sub-statuses that genuinely mean "your plan does not cover this".
// Everything else on a 403 is a different refusal.
bool isSubscriptionSubStatus(std::int64_t subStatus) {
    return subStatus == 4033 || subStatus == 3001 || subStatus == 3002;
}

HTTPDecision failure(ErrorCode code, std::string message) { return {HTTPAction::Fail, code, std::move(message), 0}; }

}

HTTPDecision decideResponse(std::int64_t statusCode, std::string_view retryAfterHeader, bool isRetry,
                            const HTTPErrorBody& body) {
    // Rate limiting (RFC 6585). Retry-After <= 0 or unparsable clamps to 1s;
    // absent header -> -1 (caller applies its own exponential backoff).
    if (statusCode == 429) {
        double retryAfter = -1;
        if (!retryAfterHeader.empty()) {
            retryAfter = num::leadingDouble(retryAfterHeader);
            if (retryAfter <= 0) retryAfter = 1.0;
        }
        return {HTTPAction::RateLimited, ErrorCode::RateLimited, {}, retryAfter};
    }

    // Auth: attempt token refresh + retry on first 401 only.
    if (statusCode == 401) {
        if (!isRetry) return {HTTPAction::RetryAuth, ErrorCode::NotAuthenticated, {}, 0};
        return failure(ErrorCode::NotAuthenticated, "Authentication required");
    }

    if (statusCode == 403) {
        // No sub-status in the body: keep the historical reading so the quality
        // cascade behaves as before. With one, only the subscription codes earn
        // a cascade; a geo-block or a quota is reported as what it is.
        if (body.subStatus != 0 && !isSubscriptionSubStatus(body.subStatus)) {
            return failure(ErrorCode::AccessDenied,
                           !body.userMessage.empty()
                               ? body.userMessage
                               : "Access denied (subStatus " + std::to_string(body.subStatus) + ")");
        }
        return failure(ErrorCode::SubscriptionRequired,
                       !body.userMessage.empty() ? body.userMessage : "Subscription required");
    }

    if (statusCode == 404) return failure(ErrorCode::TrackNotFound, "Track not found");

    if (statusCode >= 500) {
        return failure(ErrorCode::ServerError, "Server error: HTTP " + std::to_string(statusCode));
    }

    // Accept 200 (OK), 201 (Created), 204 (No Content)
    if (statusCode != 200 && statusCode != 201 && statusCode != 204) {
        return failure(ErrorCode::InvalidResponse, "Unexpected status: HTTP " + std::to_string(statusCode));
    }

    return {};
}

bool shouldRetry(std::string_view method, std::int64_t attempt, bool transportFailed, std::int64_t statusCode) {
    if (attempt >= kMaxRequestAttempts - 1) return false;

    // Idempotent methods only. GET and HEAD can be repeated safely; a repeated
    // POST/DELETE can duplicate or re-apply a mutation whose first attempt may
    // well have reached the server.
    if (method != "GET" && method != "HEAD") return false;

    if (transportFailed) return true;
    return statusCode == 429 || (statusCode >= 500 && statusCode < 600);
}

double retryDelay(std::int64_t attempt, double retryAfterSeconds) {
    if (retryAfterSeconds >= 0) return std::min(retryAfterSeconds, kMaxRetryAfterSeconds);
    // 500 ms, 1000 ms, 2000 ms, ... capped so a raised attempt ceiling cannot
    // turn into a minutes-long stall.
    const double delay = 0.5 * std::pow(2.0, static_cast<double>(std::max<std::int64_t>(0, attempt)));
    return std::min(delay, kMaxRetryAfterSeconds);
}

JL_COMPONENT_END
