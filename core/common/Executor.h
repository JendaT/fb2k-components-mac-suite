#pragma once
#include "common/DateTime.h"
#include <atomic>
JL_BEGIN
using Task = std::function<void()>;
enum class Priority { UserInitiated, Default, Utility, Background };
// Cancels when destroyed; move only. Reset on the thread or lane that the task belongs to, the task doesn't start any more;
// reset elsewhere, it may just be running. A task may reset its own token.
class TimerToken {
public:
    TimerToken() = default;
    explicit TimerToken(Task cancel) : cancel_(std::move(cancel)) {}
    TimerToken(TimerToken&& o) noexcept : cancel_(std::exchange(o.cancel_, nullptr)) {}
    TimerToken& operator=(TimerToken&& o) noexcept { if (this != &o) { reset(); cancel_ = std::exchange(o.cancel_, nullptr); } return *this; }
    ~TimerToken() { reset(); }
    void reset() { if (auto c = std::exchange(cancel_, nullptr)) c(); }
    explicit operator bool() const { return static_cast<bool>(cancel_); }
private:
    Task cancel_;
};
struct Lane {                                                      // starts tasks in order; serial unless made wider
    virtual ~Lane() = default;
    virtual void post(Task t) = 0;
    virtual void runAndWait(Task t) = 0;                           // serial lanes only, not from a task of the same lane; may run t on the calling thread, but nothing posted before it. Waits while suspended
    [[nodiscard]] virtual TimerToken after(Millis delay, Task t) = 0;   // on this lane, in the order they are due; does not advance in sleep
    virtual void dropPending() = 0;                                // tasks that haven't started, delayed ones too, but not one that runAndWait waits for; a running one looks at its CancelToken
    virtual void suspend() = 0; virtual void resume() = 0;         // holds tasks that haven't started; calls don't add up
    virtual bool waitIdle(Millis limit) = 0;                       // false: time ran out. Tasks whose delay hasn't passed don't count
};
enum class WhileTracking { Fire, Wait };                           // Wait: not while a menu is open or the mouse drags a control, but right after
struct Executor {
    virtual ~Executor() = default;
    virtual bool onMain() const = 0;
    // In order, never inline, also while a menu or modal window is open. On the Mac not if a main task opened it, from
    // postMain or a timer without WhileTracking::Wait: other such tasks and timers then wait until that task returns.
    virtual void postMain(Task t) = 0;
    virtual void post(Priority p, Task t) = 0;                     // any order
    virtual std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width = 1) = 0;        // width: tasks at once
    [[nodiscard]] virtual TimerToken after(Millis delay, Task onMain, WhileTracking w = WhileTracking::Fire) = 0;                       // does not advance in sleep
    [[nodiscard]] virtual TimerToken every(Millis interval, Millis tolerance, Task onMain, WhileTracking w = WhileTracking::Fire) = 0;  // the same
    [[nodiscard]] virtual TimerToken atWall(WallTime when, Task onMain) = 0;                         // passed during sleep: fires on waking
    virtual void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) = 0;
};
class CancelToken {
public:
    CancelToken() : flag_(std::make_shared<std::atomic<bool>>(false)) {}
    void cancel() const { flag_->store(true); }
    bool cancelled() const { return flag_->load(); }
private:
    std::shared_ptr<std::atomic<bool>> flag_;
};
class LifeToken {                                                  // stands in for a weak self in a callback; main thread only
public:
    LifeToken() = default;
    LifeToken(const LifeToken&) = delete;                          // a copy would keep the callbacks of a dead owner alive
    LifeToken& operator=(const LifeToken&) = delete;
    template <class F> auto guard(F f) const { return [w = std::weak_ptr<char>(alive_), f = std::move(f)](auto&&... a) mutable { if (w.lock()) f(std::forward<decltype(a)>(a)...); }; }
    void renew() { alive_ = std::make_shared<char>(); }            // drops every callback handed out so far
private:
    std::shared_ptr<char> alive_ = std::make_shared<char>();
};
JL_END
