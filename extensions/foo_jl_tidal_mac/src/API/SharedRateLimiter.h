//
//  SharedRateLimiter.h
//  foo_jl_tidal_mac
//
//  The one limiter of all requests, on the system's clock
//

#pragma once

#include "../Core/TidalNamespace.h"
#include "tidal/RateLimiter.h"

namespace tidal {

// Never destroyed: requests may end while the program does.
inline RateLimiter &sharedRateLimiter() {
    static RateLimiter *const limiter = new RateLimiter;
    return *limiter;
}

inline jl::WallTime limiterNow() {
    return std::chrono::time_point_cast<std::chrono::microseconds>(std::chrono::system_clock::now());
}

/// Seconds to wait before the next request.
inline double rateLimitDelay() { return sharedRateLimiter().currentDelay(limiterNow()); }

/// Record a 429; returns the backoff in seconds.
inline double recordRateLimitHit() { return sharedRateLimiter().recordRateLimitHit(limiterNow()); }

} // namespace tidal
