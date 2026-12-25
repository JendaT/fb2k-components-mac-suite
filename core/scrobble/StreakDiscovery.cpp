//
//  StreakDiscovery.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/StreakDiscovery.h"

#include <algorithm>

JL_COMPONENT_BEGIN(scrobble)

// The number of Foundation's error, which this was
static constexpr std::int64_t kCancelledCode = 3072;

WallTime shiftDays(const LocalCalendar& calendar, WallTime t, std::int64_t days) {
    const auto secondsOf = [](const CivilTime& c) { return std::chrono::seconds(c.hour * 3600 + c.minute * 60 + c.second); };
    const CivilTime from = calendar.local(t);
    const Date date = dateOfDayNumber(dayNumber(from.date) + days);
    const auto fraction = t - std::chrono::floor<std::chrono::seconds>(t);
    const WallTime shifted = calendar.startOfDay(date) + secondsOf(from) + fraction;
    const CivilTime there = calendar.local(shifted);
    if (there.date == date && secondsOf(there) == secondsOf(from)) return shifted;
    // The clocks changed between midnight and then
    const auto off = secondsOf(from) - secondsOf(there) + std::chrono::days(dayNumber(date) - dayNumber(there.date));
    const WallTime adjusted = shifted + off;
    return secondsOf(calendar.local(adjusted)) == secondsOf(from) ? adjusted : shifted;
}

StreakDiscovery::StreakDiscovery(LastFmApi& api, ScrobbleSettings& settings, std::shared_ptr<Clock> clock, std::shared_ptr<LocalCalendar> calendar,
                                 std::shared_ptr<Executor> executor)
    : api_(api), settings_(settings), clock_(std::move(clock)), calendar_(std::move(calendar)), executor_(std::move(executor)) {}

std::uint64_t StreakDiscovery::start(const std::string& user, Progress progress, Done done) {
    const RunPtr run = std::make_shared<Run>();
    run->id = ++lastId_;
    run->user = user;
    run->progress = std::move(progress);
    run->done = std::move(done);
    runs_[run->id] = run;

    // The plays of a week are asked for first, but nothing depends on them
    const WallTime weekAgo = shiftDays(*calendar_, clock_->wall(), -7);
    api_.fetchRecentCount(user, unixSeconds(weekAgo), life_.guard([this, run](const ApiReply<std::int64_t>&) {
        if (!run->done) return;
        checkDay(run, clock_->wall(), [this, run](const ApiReply<bool>& today) {
            run->walker.begin(today.value);         // an error counts as none
            if (run->progress) run->progress(run->walker.currentStreak(), false, run->walker.daysChecked());
            if (run->done) waitForNext(run);
        });
    }));
    return run->id;
}

void StreakDiscovery::cancel(std::uint64_t id) {
    const auto found = runs_.find(id);
    if (found == runs_.end()) return;
    const RunPtr run = found->second;
    runs_.erase(found);
    run->wait.reset();
    run->progress = nullptr;
    executor_->postMain(life_.guard([this, run, done = std::exchange(run->done, nullptr)] {
        done({run->walker.currentStreak(), run->walker.scrobbledToday(), false, clock_->wall(),
              ApiError{ApiError::Source::Cancelled, kCancelledCode, "Streak discovery cancelled"}});
    }));
}

/// `done` isn't called for a run that was cancelled meanwhile
void StreakDiscovery::checkDay(const RunPtr& run, WallTime day, ApiDone<bool> done) {
    const WallTime from = calendar_->startOfDay(calendar_->local(day).date);
    api_.hasPlays(run->user, from, shiftDays(*calendar_, from, 1), life_.guard([run, done = std::move(done)](const ApiReply<bool>& reply) {
        if (run->done) done(reply);
    }));
}

void StreakDiscovery::waitForNext(const RunPtr& run) {
    const std::int64_t seconds = std::clamp<std::int64_t>(settings_.get(Settings::kStreakRequestInterval), 0, 1'000'000'000);
    run->wait = executor_->after(std::chrono::seconds(seconds), [this, run = std::weak_ptr(run)] {
        if (const RunPtr r = run.lock()) next(r);
    });
}

void StreakDiscovery::next(const RunPtr& run) {
    checkDay(run, shiftDays(*calendar_, clock_->wall(), -run->walker.daysBack()), [this, run](const ApiReply<bool>& reply) {
        if (reply.error) {
            if (run->walker.onDayError() == StreakWalker::Action::Exhausted) {
                finish(run, false, reply.error);
                return;
            }
            const auto delay = std::chrono::duration_cast<Millis>(std::chrono::duration<double>(run->walker.retryDelay()));
            run->wait = executor_->after(delay, [this, weak = std::weak_ptr(run)] {
                if (const RunPtr r = weak.lock()) next(r);
            });
            return;
        }
        if (run->walker.onDayResult(reply.value) != StreakWalker::Action::CheckDay) {
            finish(run, true, std::nullopt);
            return;
        }
        executor_->postMain([run] {
            if (run->progress) run->progress(run->walker.currentStreak(), false, run->walker.daysChecked());
        });
        waitForNext(run);
    });
}

void StreakDiscovery::finish(const RunPtr& run, bool complete, std::optional<ApiError> error) {
    runs_.erase(run->id);
    executor_->postMain([run, outcome = Outcome{run->walker.currentStreak(), run->walker.scrobbledToday(), complete, clock_->wall(), std::move(error)}] {
        if (run->progress) run->progress(outcome.days, true, run->walker.daysChecked());
        run->done(outcome);
    });
}

JL_COMPONENT_END
