//
//  StreakValidity.h
//  foo_jl_scrobble_mac
//
//  Pure streak-cache validity predicate. Extracted from
//  ScrobbleStreakCache so the temporal invalidation rules (age, day
//  rollover, timezone change) are unit-testable with injected time.
//

#pragma once

#include "common/DateTime.h"

JL_COMPONENT_BEGIN(scrobble)

/// A cached streak is fresh iff it was calculated, is younger than
/// cacheDuration, the local day has not rolled over, and the timezone
/// identifier is unchanged. All inputs injected for determinism.
inline bool StreakCacheIsValid(std::optional<WallTime> calculatedAt, WallTime now,
                               std::chrono::duration<double> cacheDuration,
                               std::optional<WallTime> storedMidnight, WallTime currentMidnight,
                               const std::optional<std::string>& storedTimezoneName,
                               std::string_view currentTimezoneName) {
    // 1. Must have been calculated
    if (!calculatedAt) {
        return false;
    }

    // 2. Check cache duration
    if (now - *calculatedAt > cacheDuration) {
        return false;
    }

    // 3. Check day rollover
    if (storedMidnight != currentMidnight) {
        return false;
    }

    // 4. Check timezone change
    return storedTimezoneName == currentTimezoneName;
}
JL_COMPONENT_END
