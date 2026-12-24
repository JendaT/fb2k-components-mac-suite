#include "Services.h"
#include "common/QueuedLane.h"
#import <Foundation/Foundation.h>
#include <algorithm>
#include <mutex>
#include <pthread.h>
JL_BEGIN
namespace {
// An exception that gets here ends the program, as one that leaves a block does.
void runTask(void* context) noexcept {
    @autoreleasepool {
        const std::unique_ptr<Task> task(static_cast<Task*>(context));
        (*task)();
    }
}

// Not a block: copying one would copy the task's captures.
void async(dispatch_queue_t queue, Task t) { dispatch_async_f(queue, new Task(std::move(t)), runTask); }

qos_class_t qosOf(Priority p) {
    switch (p) {
        case Priority::UserInitiated: return QOS_CLASS_USER_INITIATED;
        case Priority::Default: return QOS_CLASS_DEFAULT;
        case Priority::Utility: return QOS_CLASS_UTILITY;
        case Priority::Background: return QOS_CLASS_BACKGROUND;
    }
    return QOS_CLASS_DEFAULT;
}

// Never negative, and short enough to be added to any time.
std::int64_t nanos(Millis t) {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(std::clamp<Millis>(t, Millis(0), std::chrono::years(100))).count();
}

// What dispatch_after allows itself.
std::uint64_t leewayOf(std::int64_t delay) {
    return std::clamp<std::uint64_t>(static_cast<std::uint64_t>(delay) / 10, NSEC_PER_MSEC, 60 * NSEC_PER_SEC);
}

class Timer : public std::enable_shared_from_this<Timer> {
public:
    Timer(Task t, bool repeats) : task_(std::make_shared<Task>(std::move(t))), repeats_(repeats) {}
    ~Timer() { stop(); }

    // Without an interval it fires once.
    TimerToken onQueue(dispatch_queue_t queue, dispatch_time_t start, std::uint64_t interval, std::uint64_t leeway) {
        const auto self = shared_from_this();
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
        dispatch_source_set_timer(source, start, interval, leeway);
        dispatch_source_set_event_handler(source, ^{ self->fire(); });
        {
            std::lock_guard lock(mutex_);
            source_ = source;
        }
        dispatch_activate(source);
        return token();
    }
    // In the default mode only, which the run loop leaves while a menu is open, a control is dragged or a modal window is up.
    TimerToken onRunLoop(std::int64_t delay, std::int64_t interval, std::int64_t tolerance) {
        const auto self = shared_from_this();
        CFRunLoopTimerRef timer = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + static_cast<double>(delay) / NSEC_PER_SEC,
                                                                  static_cast<double>(interval) / NSEC_PER_SEC, 0, 0, ^(CFRunLoopTimerRef) { self->fire(); });
        CFRunLoopTimerSetTolerance(timer, static_cast<double>(tolerance) / NSEC_PER_SEC);
        {
            std::lock_guard lock(mutex_);
            timer_ = timer;
        }
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopDefaultMode);
        return token();
    }

private:
    void fire() {
        const auto self = shared_from_this();                      // stop() may drop the handler, and this with it
        @autoreleasepool {
            std::shared_ptr<Task> task;
            {
                std::lock_guard lock(mutex_);
                task = task_;
                if (!repeats_) task_ = nullptr;
            }
            if (!repeats_) stop();
            if (task) run(*task);
        }
    }
    static void run(const Task& t) noexcept { t(); }
    TimerToken token() {
        return TimerToken([self = shared_from_this()] {
            std::shared_ptr<Task> gone;                            // its captures go without the lock
            {
                std::lock_guard lock(self->mutex_);
                gone = std::exchange(self->task_, nullptr);
            }
            self->stop();
        });
    }
    void stop() {
        dispatch_source_t source;
        CFRunLoopTimerRef timer;
        {
            std::lock_guard lock(mutex_);
            source = std::exchange(source_, nil);
            timer = std::exchange(timer_, nullptr);
        }
        if (source) dispatch_source_cancel(source);
        if (timer) { CFRunLoopTimerInvalidate(timer); CFRelease(timer); }
    }

    std::mutex mutex_;
    std::shared_ptr<Task> task_;
    const bool repeats_;
    dispatch_source_t source_ = nil;
    CFRunLoopTimerRef timer_ = nullptr;
};

TimerToken once(dispatch_queue_t queue, Millis delay, Task t) {
    const std::int64_t ns = nanos(delay);
    return std::make_shared<Timer>(std::move(t), false)->onQueue(queue, dispatch_time(DISPATCH_TIME_NOW, ns), DISPATCH_TIME_FOREVER, leewayOf(ns));
}

class DispatchLane final : public LaneHost {
public:
    DispatchLane(const std::string& name, Priority p, bool serial)
        : queue_(make(name, p, serial ? DISPATCH_QUEUE_SERIAL : DISPATCH_QUEUE_CONCURRENT)), timers_(make(name + ".timers", p, DISPATCH_QUEUE_SERIAL)) {}
    void start(Task t) override { async(queue_, std::move(t)); }
    // Objects that a task autoreleases go with it.
    void run(Task& t) override { @autoreleasepool { LaneHost::run(t); } }
    // Through the queue, so that dispatch raises what runs there to the priority of the thread that waits.
    void sync(const Task& body) override {
        dispatch_sync_f(queue_, const_cast<Task*>(&body), [](void* context) noexcept { (*static_cast<const Task*>(context))(); });
    }
    // Not on the lane's own queue: a task joins the lane when its time has come, not after what is running then. Nor on a
    // global one, which keeps no order and starts nothing while blocked tasks have all its threads.
    TimerToken timer(Millis delay, Task fired) override { return once(timers_, delay, std::move(fired)); }
private:
    static dispatch_queue_t make(const std::string& name, Priority p, dispatch_queue_attr_t kind) {
        return dispatch_queue_create(name.c_str(), dispatch_queue_attr_make_with_qos_class(kind, qosOf(p), 0));
    }
    const dispatch_queue_t queue_, timers_;
};

struct MacExecutor final : Executor {
    bool onMain() const override { return pthread_main_np() != 0; }
    void postMain(Task t) override { async(dispatch_get_main_queue(), std::move(t)); }
    void post(Priority p, Task t) override { async(dispatch_get_global_queue(qosOf(p), 0), std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string name, Priority p, int width) override {
        return std::make_shared<QueuedLane>(std::make_unique<DispatchLane>(name, p, width <= 1), width);
    }
    TimerToken after(Millis delay, Task onMain, WhileTracking w) override {
        if (w == WhileTracking::Fire) return once(dispatch_get_main_queue(), delay, std::move(onMain));
        return std::make_shared<Timer>(std::move(onMain), false)->onRunLoop(nanos(delay), 0, 0);
    }
    TimerToken every(Millis interval, Millis tolerance, Task onMain, WhileTracking w) override {
        const std::int64_t step = nanos(std::max(interval, Millis(1))), slack = nanos(tolerance);
        const auto timer = std::make_shared<Timer>(std::move(onMain), true);
        if (w == WhileTracking::Wait) return timer->onRunLoop(step, step, slack);
        return timer->onQueue(dispatch_get_main_queue(), dispatch_time(DISPATCH_TIME_NOW, step), static_cast<std::uint64_t>(step), static_cast<std::uint64_t>(slack));
    }
    TimerToken atWall(WallTime when, Task onMain) override {
        const auto now = std::chrono::system_clock::now();
        // Compared before it is subtracted: the difference of far times would overflow.
        const std::int64_t left = when <= now ? 0 : nanos(std::chrono::ceil<Millis>(std::min<WallTime>(when, std::chrono::ceil<WallTime::duration>(now + std::chrono::years(100))) - now));
        return std::make_shared<Timer>(std::move(onMain), false)->onQueue(dispatch_get_main_queue(), dispatch_walltime(nullptr, left), DISPATCH_TIME_FOREVER, leewayOf(left));
    }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) override {
        dispatch_apply_f(n, DISPATCH_APPLY_AUTO, const_cast<std::function<void(std::size_t)>*>(&body), [](void* context, std::size_t i) noexcept {
            @autoreleasepool { (*static_cast<const std::function<void(std::size_t)>*>(context))(i); }
        });
    }
};
}
std::shared_ptr<Executor> makeExecutor() { return std::make_shared<MacExecutor>(); }
JL_END
