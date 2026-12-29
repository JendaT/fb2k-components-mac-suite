//
//  IntakeAfterExecute.cpp
//  foo_jl_intake
//

#include "intake/IntakeAfterExecute.h"

#include <iterator>
#include <unordered_map>
#include <utility>

#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

std::function<void(const LoaderStatus &)> AfterExecute::after(const std::string &stem, const std::vector<std::string> &ids,
                                                              const RunFollowUps &choice, bool earlierSession) {
    auto job = std::make_shared<Job>();
    job->stem = stem;
    job->ids = ids;
    job->choice = choice;
    job->earlierSession = earlierSession;
    unfinished_.push_back(job);
    return [this, job](const LoaderStatus &status) { onReload(job, status); };
}

void AfterExecute::nothingFor(const Job &job, const std::string &why) const {
    logInfo("execute: no swap or delete after run " + job.stem + ": " + why);
}

// After a load that failed, the statuses are not those the run left.
void AfterExecute::onReload(const JobPtr &job, const LoaderStatus &status) {
    if (runs_.stopped()) return;
    if (reloadTimedOut(status) && job->reloadsTimedOut < std::size(kReloadRetryWaits)) {
        const Millis wait = kReloadRetryWaits[job->reloadsTimedOut++];
        logInfo("execute: the status reload after run " + job->stem + " timed out; trying again in " +
                std::to_string(wait.count() / 1000) + " s");
        job->reloadRetry = runs_.host().executor->after(wait, [this, weak = std::weak_ptr<Job>(job)] {
            const JobPtr waiting = weak.lock();
            if (!waiting || runs_.stopped()) return;
            waiting->reloadRetry.reset();
            runs_.host().refresh([this, waiting](const LoaderStatus &again) { onReload(waiting, again); });
        });
        return;
    }
    if (status.state != LoaderState::Ready) {
        ActivityResult result;
        result.succeeded = false;
        result.reason = job->choice.deleteLocal ? "no status after placing; swap and delete by hand"
                                                : "no status after placing; swap by hand";
        result.detail = "The status reload after the placement did not succeed. Use Swap to library paths" +
                        std::string(job->choice.deleteLocal ? ", then Delete local copy\xE2\x80\xA6" : "") + " by hand.";
        const std::string key = activityRunKey(job->stem) + "-swap";
        runs_.host().hub->begin(key, ActivityKind::Swap, job->ids.size(), std::string());
        runs_.host().hub->end(key, std::move(result));
        nothingFor(*job, "the reload after it did not succeed (" + std::string(loaderStateName(status.state)) +
                             (status.error.empty() ? "" : ": " + status.error) + ")");
        std::erase(unfinished_, job);
        return;
    }
    queue_.push_back(job);
    next();
}

void AfterExecute::end() {
    std::erase(unfinished_, active_);
    active_.reset();
    next();
}

void AfterExecute::callEnded(std::uint64_t token) {
    if (token == 0 || token != gcToken_) return;
    gcToken_ = 0;
    end();
}

void AfterExecute::next() {
    if (runs_.stopped() || active_ || queue_.empty()) return;
    active_ = queue_.front();
    queue_.pop_front();
    start(JobPtr(active_));
}

void AfterExecute::start(const JobPtr &job) {
    if (job->earlierSession) logInfo(earlierRunFollowUpLine(job->stem, job->choice));
    const std::shared_ptr<const IntakeView> view = runs_.host().view();
    if (!view || view->isInert()) {
        nothingFor(*job, view ? "intake is inert: " + view->inertReason() : "no intake data");
        return end();
    }
    const FollowUpSwapPlan plan =
        planFollowUpSwap(job->ids, [&view](const std::string &id) { return view->snapshot().recordForId(id); });
    for (const auto &[id, why] : plan.notSwapped) {
        logDebug("execute: run " + job->stem + ": no swap for " + id + ": " + why);
    }
    if (plan.swap.empty()) {
        nothingFor(*job, "none of its roots is placed with placed.verified");
        return end();
    }
    job->swapped = plan.swap;
    IncomeSwap::All all;
    all.ids.insert(plan.swap.begin(), plan.swap.end());
    const IncomeRowCensus census = swap_.census(*view, all.ids, swap_.activePlaylist());
    all.playlists = census.playlists;
    logInfo("execute: after run " + job->stem + ": swap for " + rootCountText(plan.swap.size()) + " (" +
            std::to_string(census.total) + " playlist row(s) in " + std::to_string(census.playlists.size()) +
            " playlist(s))" + (job->choice.deleteLocal ? ", then delete" : ""));
    all.done = [this, job] {
        if (job->choice.deleteLocal) return removeCopies(job);
        end();
    };
    all.refused = [stem = job->stem](const std::string &why) {
        // The rows it leaves keep their album's local copy.
        logInfo("execute: after run " + stem + ": a playlist was not swapped: " + why);
        return true;
    };
    swap_.swapAll(std::move(all));
}

void AfterExecute::removeCopies(const JobPtr &job) {
    const LaneRunsHost &host = runs_.host();
    const std::shared_ptr<const IntakeView> view = host.view();
    std::string refusal = runs_.whyNotStartable();
    if (refusal.empty() && !view) refusal = "no intake data to check the playlists";
    if (refusal.empty() && view->isInert()) refusal = "intake is inert: " + view->inertReason();
    std::uint64_t token = 0;
    if (refusal.empty()) {
        token = runs_.lane().acquire(LaneHolder::Mutating);
        if (token == 0) refusal = "another intake command is still running";
    }
    std::unordered_map<std::string, std::size_t> left;
    std::size_t unchecked = 0;
    if (refusal.empty()) {
        const IncomeRowCensus census =
            swap_.census(*view, RootIds(job->swapped.begin(), job->swapped.end()), swap_.activePlaylist());
        for (const IncomeRowCensus::Row &row : census.rows) left[row.rootId] += row.entries;
        unchecked = census.unchecked;
    }
    const FollowUpGcPlan plan = planFollowUpGc(
        job->swapped, [&view](const std::string &id) { return view ? view->snapshot().recordForId(id) : nullptr; }, left,
        unchecked, refusal);
    for (const FollowUpSkip &skip : plan.skipped) {
        logInfo(followUpSkipLine(job->stem, skip));
        host.errors->set(skip.id, followUpSkipTooltip(skip), skip.baseline);
    }
    if (!plan.gc.empty()) {
        ActionEntry entry;
        entry.action = IntakeAction::DeleteLocal;
        entry.title = "Delete local copy";
        entry.enabled = true;
        entry.roots = plan.gc;
        logDebug("delete-local: \"Then delete the local copies\" in the Execute sheet confirms gc for " +
                 rootCountText(plan.gc.size()) + " of run " + job->stem);
        gcToken_ = token;
        runs_.run(entry, std::string(), token);
        if (runs_.lane().busy()) return;  // callEnded goes on
        gcToken_ = 0;
    } else {
        runs_.releaseLane(token);
    }
    if (!plan.skipped.empty()) host.refresh(nullptr);
    end();
}

void AfterExecute::stop() {
    for (const JobPtr &job : unfinished_) {
        if (job != active_ || gcToken_ == 0) logInfo(followUpQuitLine(job->stem, job->choice));
    }
    unfinished_.clear();
    queue_.clear();
}

JL_COMPONENT_END
