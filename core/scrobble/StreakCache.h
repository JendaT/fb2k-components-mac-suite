//
//  StreakCache.h
//  foo_jl_scrobble_mac
//
//  The listening streak as far as it is known, kept in memory only.
//  Main thread.
//

#pragma once

#include "scrobble/StreakValidity.h"

JL_COMPONENT_BEGIN(scrobble)

struct StreakCache {
    std::int64_t streakDays = 0;
    bool scrobbledToday = false;
    bool isDiscoveryComplete = false;               // a gap was found
    bool discoveryInProgress = false;
    std::int64_t lastCheckedDay = 0;                // days back from today that have been checked

    // When, on which local day and in which time zone the streak was worked out
    std::optional<WallTime> calculatedAt;
    std::optional<WallTime> todayMidnight;
    std::optional<std::string> timezoneName;

    /// Age, day rollover, time zone
    bool isValid(std::chrono::duration<double> cacheDuration, WallTime now, WallTime currentMidnight,
                 std::string_view currentTimezoneName) const {
        return StreakCacheIsValid(calculatedAt, now, cacheDuration, todayMidnight, currentMidnight, timezoneName,
                                  currentTimezoneName);
    }

    /// The streak may be longer: discovery was interrupted, or never ran
    bool needsMoreDiscovery() const { return !isDiscoveryComplete && !discoveryInProgress; }
};

JL_COMPONENT_END
