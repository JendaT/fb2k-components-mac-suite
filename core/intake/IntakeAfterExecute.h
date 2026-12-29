//
//  IntakeAfterExecute.h
//  foo_jl_intake
//
//  What the user chose to follow an execute run (IntakeExecuteFollowUp): once
//  the reload after the run is back, the playlist rows of the albums that are
//  placed now are swapped to their library copies, in every playlist and
//  without the lane; then, if chosen, their local copies are deleted. The tick
//  was the confirmation, for exactly these albums: gc's guard still holds, and
//  an album keeps its local copy, with an Info line and a tooltip, while a row
//  still plays it or could not be checked. A reload that timed out is asked
//  for again (kReloadRetryWaits); when none succeeds, the status bar says that
//  the swap is left to the user, since that is what the tick had promised.
//  One run's after the other. A quit drops what is left, with a line for each
//  run, since its run file is gone; a gc that runs goes on.
//
//  Main thread only. For good, as LaneRuns.
//

#pragma once

#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "intake/IntakeExecuteFollowUp.h"
#include "intake/IntakeIncomeSwap.h"
#include "intake/IntakeLaneRuns.h"

JL_COMPONENT_BEGIN(intake)

class AfterExecute {
public:
    // `runs`, `swap`: for good.
    AfterExecute(LaneRuns &runs, IncomeSwap &swap) : runs_(runs), swap_(swap) {}
    AfterExecute(const AfterExecute &) = delete;
    AfterExecute &operator=(const AfterExecute &) = delete;

    // ExecuteHost::afterRun.
    std::function<void(const LoaderStatus &)> after(const std::string &stem, const std::vector<std::string> &ids,
                                                    const RunFollowUps &choice, bool earlierSession);
    // LaneRunsHost::followUps and ended.
    bool pending() const { return !unfinished_.empty(); }
    void callEnded(std::uint64_t token);

    // on_quit, after LaneRuns stop().
    void stop();

private:
    struct Job {
        std::string stem;
        std::vector<std::string> ids;
        RunFollowUps choice;
        bool earlierSession = false;
        std::vector<std::string> swapped;  // the albums whose rows were
        std::size_t reloadsTimedOut = 0;
        TimerToken reloadRetry;
    };
    using JobPtr = std::shared_ptr<Job>;

    void onReload(const JobPtr &job, const LoaderStatus &status);
    void next();
    void start(const JobPtr &job);
    void nothingFor(const Job &job, const std::string &why) const;
    void removeCopies(const JobPtr &job);
    void end();

    LaneRuns &runs_;
    IncomeSwap &swap_;
    std::vector<JobPtr> unfinished_;  // every one, as their runs ended
    std::deque<JobPtr> queue_;        // of them, those whose reload is back
    JobPtr active_;
    std::uint64_t gcToken_ = 0;  // of the active one's gc, 0: none
};

JL_COMPONENT_END
