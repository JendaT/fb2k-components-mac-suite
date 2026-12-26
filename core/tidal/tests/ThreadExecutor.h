#pragma once
// An executor with real threads, for what waits on one thread for another. The test's own thread is the main one: what
// is posted there runs in spinUntil. Never destroy it, as its threads may outlive a test.

#include "common/QueuedLane.h"
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

JL_COMPONENT_BEGIN(tidal)

class ThreadExecutor final : public Executor {
public:
    bool onMain() const override { return std::this_thread::get_id() == main_; }
    void postMain(Task t) override {
        {
            const std::lock_guard lock(mutex_);
            tasks_.push_back(std::move(t));
        }
        posted_.notify_all();
    }
    void post(Priority, Task t) override { std::thread(std::move(t)).detach(); }
    std::shared_ptr<Lane> makeLane(std::string, Priority, int width) override { return std::make_shared<QueuedLane>(std::make_unique<Host>(), width); }
    TimerToken after(Millis delay, Task t, WhileTracking) override {
        return later(delay, [this, t = std::move(t)] { postMain(t); });
    }
    TimerToken every(Millis, Millis, Task, WhileTracking) override { return {}; }
    TimerToken atWall(WallTime, Task) override { return {}; }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override {
        for (std::size_t i = 0; i < n; ++i) body(i);
    }

    /// Runs what is posted to the main thread until done() says so. False: time
    /// ran out.
    bool spinUntil(const std::function<bool()> &done, Millis limit = Millis(30000)) {
        const auto end = std::chrono::steady_clock::now() + limit;
        while (!done()) {
            if (std::chrono::steady_clock::now() >= end) return false;
            Task next;
            {
                std::unique_lock lock(mutex_);
                if (tasks_.empty()) posted_.wait_for(lock, std::chrono::milliseconds(2));
                if (tasks_.empty()) continue;
                next = std::move(tasks_.front());
                tasks_.pop_front();
            }
            next();
        }
        return true;
    }

private:
    static TimerToken later(Millis delay, Task fired) {
        const auto live = std::make_shared<std::atomic<bool>>(true);
        std::thread([live, delay, fired = std::move(fired)] {
            std::this_thread::sleep_for(delay);
            if (live->exchange(false)) fired();
        }).detach();
        return TimerToken([live] { *live = false; });
    }
    struct Host final : LaneHost {
        void start(Task t) override { std::thread(std::move(t)).detach(); }
        TimerToken timer(Millis delay, Task fired) override { return later(delay, std::move(fired)); }
    };

    const std::thread::id main_ = std::this_thread::get_id();
    std::mutex mutex_;
    std::condition_variable posted_;
    std::deque<Task> tasks_;
};

JL_COMPONENT_END
