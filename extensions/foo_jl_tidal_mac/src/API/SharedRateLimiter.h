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

/// Never destroyed: requests may end while the program does.
inline const std::shared_ptr<RateLimiter> &sharedRateLimiter() {
    static const auto *const limiter = new std::shared_ptr<RateLimiter>(std::make_shared<RateLimiter>());
    return *limiter;
}

/// Seconds to wait before the next request.
inline double rateLimitDelay() {
    return sharedRateLimiter()->currentDelay(
        std::chrono::time_point_cast<std::chrono::microseconds>(std::chrono::system_clock::now()));
}

} // namespace tidal
