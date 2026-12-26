#pragma once
#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>
#include "common/QueuedLane.h"

// An executor with real threads, for what waits on one thread for another. The test's own thread is the main one: what is
// posted there runs in spinUntil. Never destroy it, as its threads may outlive a test.
class ThreadExecutor final : public jl::Executor {
public:
    bool onMain() const override { return std::this_thread::get_id() == main_; }
    void postMain(jl::Task t) override {
        { std::lock_guard lock(mutex_); tasks_.push_back(std::move(t)); }
        posted_.notify_all();
    }
    void post(jl::Priority p, jl::Task t) override { lastPriority = p; std::thread(std::move(t)).detach(); }
    std::shared_ptr<jl::Lane> makeLane(std::string name, jl::Priority, int width) override {
        { std::lock_guard lock(mutex_); lanes_.push_back(std::move(name)); }
        return std::make_shared<jl::QueuedLane>(std::make_unique<Host>(), width);
    }
    jl::TimerToken after(jl::Millis delay, jl::Task t, jl::WhileTracking) override { return later(delay, [this, t = std::move(t)] { postMain(t); }); }
    jl::TimerToken every(jl::Millis, jl::Millis, jl::Task, jl::WhileTracking) override { return {}; }
    jl::TimerToken atWall(jl::WallTime, jl::Task) override { return {}; }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) override { for (std::size_t i = 0; i < n; ++i) body(i); }

    // Runs what is posted to the main thread until done() says so. False: time ran out.
    bool spinUntil(const std::function<bool()>& done, double seconds = 10) {
        const auto end = std::chrono::steady_clock::now() + std::chrono::duration<double>(seconds);
        while (!done()) {
            if (std::chrono::steady_clock::now() >= end) return false;
            jl::Task next;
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
    std::size_t waitingForMain() { std::lock_guard lock(mutex_); return tasks_.size(); }
    std::atomic<jl::Priority> lastPriority{jl::Priority::Default};   // of post
    void spinFor(double seconds) { spinUntil([] { return false; }, seconds); }
    std::vector<std::string> laneNames() { std::lock_guard lock(mutex_); return lanes_; }

private:
    static jl::TimerToken later(jl::Millis delay, jl::Task fired) {
        const auto live = std::make_shared<std::atomic<bool>>(true);
        std::thread([live, delay, fired = std::move(fired)] {
            std::this_thread::sleep_for(delay);
            if (live->exchange(false)) fired();
        }).detach();
        return jl::TimerToken([live] { *live = false; });
    }
    struct Host final : jl::LaneHost {
        void start(jl::Task t) override { std::thread(std::move(t)).detach(); }
        jl::TimerToken timer(jl::Millis delay, jl::Task fired) override { return later(delay, std::move(fired)); }
    };

    const std::thread::id main_ = std::this_thread::get_id();
    std::mutex mutex_;
    std::condition_variable posted_;
    std::deque<jl::Task> tasks_;
    std::vector<std::string> lanes_;
};
