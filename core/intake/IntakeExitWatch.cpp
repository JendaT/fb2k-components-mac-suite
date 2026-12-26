//
//  IntakeExitWatch.cpp
//  foo_jl_intake
//

#include "intake/IntakeExitWatch.h"

#include <atomic>
#include <mutex>
#include <utility>

JL_COMPONENT_BEGIN(intake)

namespace {

struct Watched {
    std::atomic<bool> done{false};
    std::int64_t pid = 0;
    std::function<void(std::int64_t pid, bool seen)> ended;
    Task onExit;

    // False when it is over already: reported or cancelled.
    bool finish() {
        if (done.exchange(true)) return false;
        std::shared_ptr<void> armed;  // let go of after the lock
        const std::lock_guard<std::mutex> lock(mutex_);
        armed.swap(armed_);
        return true;
    }

    void hold(std::shared_ptr<void> armed) {
        const std::lock_guard<std::mutex> lock(mutex_);
        if (!done.load()) armed_ = std::move(armed);
    }

    // On the lane.
    void report(bool seen) {
        if (!finish()) return;
        if (ended) ended(pid, seen);
        const Task handler = std::exchange(onExit, nullptr);
        if (handler) handler();
    }

private:
    std::mutex mutex_;
    std::shared_ptr<void> armed_;  // guarded by mutex_
};

class LaneExitWatch final : public ExitWatch {
public:
    explicit LaneExitWatch(std::shared_ptr<Watched> watched) : watched_(std::move(watched)) {}
    ~LaneExitWatch() override { watched_->finish(); }
    void cancel() override { watched_->finish(); }

private:
    std::shared_ptr<Watched> watched_;
};

} // anonymous namespace

std::unique_ptr<ExitWatch> watchExit(const ExitWatchSystem &system, std::int64_t pid, const ProcessStartTime &start,
                                     std::shared_ptr<Lane> lane, Task onExit) {
    auto watched = std::make_shared<Watched>();
    watched->pid = pid;
    watched->ended = system.ended;
    watched->onExit = std::move(onExit);
    watched->hold(system.arm(pid, [watched, lane] { lane->post([watched] { watched->report(true); }); }));
    lane->post([watched, start, live = system.live] {
        if (!watched->done.load() && !live(watched->pid, start)) watched->report(false);
    });
    return std::make_unique<LaneExitWatch>(std::move(watched));
}

JL_COMPONENT_END
