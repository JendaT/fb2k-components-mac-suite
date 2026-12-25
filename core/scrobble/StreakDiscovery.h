//
//  StreakDiscovery.h
//  foo_jl_scrobble_mac
//
//  How many days in a row the user scrobbled: asks Last.fm day by day, from today back, until a day without any
//

#pragma once

#include "scrobble/LastFmApi.h"
#include "scrobble/ScrobbleSettings.h"
#include "scrobble/StreakWalker.h"

JL_COMPONENT_BEGIN(scrobble)

/// The same time of day `days` days later in the user's calendar. A time that the clocks skipped moves on.
WallTime shiftDays(const LocalCalendar& calendar, WallTime t, std::int64_t days);

/// Main thread, and so are the callbacks
class StreakDiscovery {
public:
    StreakDiscovery(LastFmApi& api, ScrobbleSettings& settings, std::shared_ptr<Clock> clock, std::shared_ptr<LocalCalendar> calendar,
                    std::shared_ptr<Executor> executor);

    /// The last one always says complete, also after an error
    using Progress = std::function<void(std::int64_t streak, bool complete, std::int64_t daysChecked)>;
    struct Outcome {
        std::int64_t days = 0;
        bool scrobbledToday = false;
        bool complete = false;                      // a day without plays was found; false after an error or cancel
        WallTime calculatedAt{};
        std::optional<ApiError> error;
    };
    using Done = std::function<void(const Outcome&)>;

    /// The number is for cancel. `done` comes once, never before this returns.
    std::uint64_t start(const std::string& user, Progress progress, Done done);
    void cancel(std::uint64_t id);

private:
    struct Run {
        std::uint64_t id = 0;
        std::string user;
        StreakWalker walker;
        Progress progress;
        Done done;                                  // none once it is cancelled
        TimerToken wait;
    };
    using RunPtr = std::shared_ptr<Run>;
    void checkDay(const RunPtr& run, WallTime day, ApiDone<bool> done);
    void waitForNext(const RunPtr& run);
    void next(const RunPtr& run);
    void finish(const RunPtr& run, bool complete, std::optional<ApiError> error);

    LastFmApi& api_;
    ScrobbleSettings& settings_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<LocalCalendar> calendar_;
    std::shared_ptr<Executor> executor_;
    std::map<std::uint64_t, RunPtr> runs_;
    std::uint64_t lastId_ = 0;
    LifeToken life_;
};

JL_COMPONENT_END
