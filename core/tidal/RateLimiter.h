//
//  RateLimiter.h
//
//  Exponential backoff rate limiter for API requests
//

#pragma once

#include "common/DateTime.h"
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// Any thread. Follows the wall clock, so a clock set back prolongs a wait.
class RateLimiter {
public:
    /// Record a rate limit response (429). Returns the delay in seconds before
    /// the next request should be made.
    double recordRateLimitHit(WallTime now);

    /// Record a successful response - resets backoff
    void recordSuccess();

    /// Seconds to wait before the next request (0 if no delay needed)
    double currentDelay(WallTime now);

private:
    std::mutex mutex_;
    double backoff_ = 0;
    std::optional<WallTime> expiry_;
};

JL_COMPONENT_END
