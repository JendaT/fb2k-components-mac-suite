#include "tidal/RateLimiter.h"
#include "tidal/TidalConstants.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

double RateLimiter::recordRateLimitHit(WallTime now) {
    const std::lock_guard lock(mutex_);
    backoff_ = backoff_ == 0 ? kRateLimitInitialBackoff
                             : std::min(backoff_ * kRateLimitBackoffMultiplier, kRateLimitMaxBackoff);
    expiry_ = now + std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::duration<double>(backoff_));
    return backoff_;
}

void RateLimiter::recordSuccess() {
    const std::lock_guard lock(mutex_);
    backoff_ = 0;
    expiry_.reset();
}

double RateLimiter::currentDelay(WallTime now) {
    const std::lock_guard lock(mutex_);
    if (!expiry_) return 0;
    const double remaining = std::chrono::duration<double>(*expiry_ - now).count();
    if (remaining > 0) return remaining;
    expiry_.reset();
    return 0;
}

JL_COMPONENT_END
