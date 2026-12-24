#include "Services.h"
#include "common/QueuedLane.h"
#include <windows.h>
#include <algorithm>
#include <atomic>
#include <cassert>
#include <condition_variable>
#include <deque>
#include <map>
#include <mutex>
#include <set>
JL_BEGIN
namespace {
void run(const Task& t) noexcept { t(); }

// ---- Thread pool

struct Work { Task task; bool background; };

void CALLBACK runWork(PTP_CALLBACK_INSTANCE, void* context) noexcept {
    const std::unique_ptr<Work> work(static_cast<Work*>(context));
    const bool background = work->background && SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);
    work->task();
    work->task = nullptr;
    if (background) SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_END);
}

void submit(Priority p, Task t) {
    TP_CALLBACK_ENVIRON environment;
    InitializeThreadpoolEnvironment(&environment);
    SetThreadpoolCallbackPriority(&environment, p == Priority::UserInitiated ? TP_CALLBACK_PRIORITY_HIGH : p == Priority::Default ? TP_CALLBACK_PRIORITY_NORMAL : TP_CALLBACK_PRIORITY_LOW);
    SetThreadpoolCallbackRunsLong(&environment);                   // our tasks read files and wait: the pool adds threads instead of queueing behind them
    Work* work = new Work{std::move(t), p == Priority::Background};
    while (!TrySubmitThreadpoolCallback(runWork, work, &environment)) Sleep(1);   // out of memory. A lost task would hang its lane
    DestroyThreadpoolEnvironment(&environment);
}

// ---- Timers of the pool

// The component's own clock, so that no timer is early by it. In units of 100 ns; stops in sleep. Never destroyed, since a
// callback may come late.
std::int64_t awakeNow() {
    static const Clock& clock = **new std::shared_ptr<Clock>(makeClock());
    return clock.awake().count() / 100;
}
std::int64_t wallNow() {                                           // the same units, since 1601
    FILETIME f;
    GetSystemTimeAsFileTime(&f);
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(f.dwHighDateTime) << 32 | f.dwLowDateTime);
}
constexpr std::int64_t kMilli = 10000;                             // a millisecond in these units
constexpr std::int64_t kFar = 100ll * 366 * 24 * 3600 * 1000 * kMilli;
std::int64_t units(Millis t) { return std::clamp<Millis>(t, Millis(0), std::chrono::years(100)).count() * kMilli; }
DWORD leewayOf(std::int64_t delay) { return static_cast<DWORD>(std::clamp<std::int64_t>(delay / kMilli / 10, 1, 60000)); }   // as on the Mac

// Calls `fired` on a thread of the pool; it must be short.
class PoolTimer : public std::enable_shared_from_this<PoolTimer> {
public:
    enum class By { Awake, Wall };
    // due: on the clock that `by` names. Without an interval it fires once.
    static TimerToken start(By by, std::int64_t due, std::int64_t interval, DWORD leeway, Task fired) {
        const auto t = std::make_shared<PoolTimer>();
        t->by_ = by; t->due_ = due; t->interval_ = interval; t->leeway_ = leeway;
        t->fired_ = std::make_shared<Task>(std::move(fired));
        {
            Registry& r = registry();
            std::lock_guard lock(r.mutex);
            t->id_ = ++r.lastId;
            r.timers.emplace(t->id_, t);
        }
        {
            std::lock_guard lock(t->mutex_);
            while (!(t->handle_ = CreateThreadpoolTimer(called, reinterpret_cast<void*>(t->id_), nullptr))) Sleep(1);
            t->arm();
        }
        return TimerToken([t] { t->stop(); });
    }

private:
    // A callback may still come after its timer was closed, so it gets a number and not a pointer. Never destroyed, for
    // the same reason.
    struct Registry { std::mutex mutex; std::map<std::uintptr_t, std::shared_ptr<PoolTimer>> timers; std::uintptr_t lastId = 0; };
    static Registry& registry() { static Registry* r = new Registry; return *r; }

    static void CALLBACK called(PTP_CALLBACK_INSTANCE, void* context, PTP_TIMER) noexcept {
        std::shared_ptr<PoolTimer> t;
        {
            Registry& r = registry();
            std::lock_guard lock(r.mutex);
            if (const auto it = r.timers.find(reinterpret_cast<std::uintptr_t>(context)); it != r.timers.end()) t = it->second;
        }
        if (t) t->tick();
    }
    // With the lock held.
    void arm() {
        std::int64_t at = due_;                                    // above 0: a point of the wall clock, followed through sleep and when the clock is set
        if (by_ == By::Awake) at = -std::max<std::int64_t>(due_ - awakeNow(), 1);
        else at = std::max<std::int64_t>(at, 1);
        FILETIME f{static_cast<DWORD>(static_cast<std::uint64_t>(at) & 0xFFFFFFFF), static_cast<DWORD>(static_cast<std::uint64_t>(at) >> 32)};
        SetThreadpoolTimer(handle_, &f, 0, leeway_);
    }
    void tick() {
        std::shared_ptr<Task> fired;
        {
            std::lock_guard lock(mutex_);
            if (!handle_) return;
            const std::int64_t now = by_ == By::Awake ? awakeNow() : wallNow();
            if (now < due_) { arm(); return; }                     // it counted time in sleep, or the clock was set back
            fired = fired_;
            if (interval_ > 0) {                                   // missed turns aren't made up for
                due_ += interval_ * ((now - due_) / interval_ + 1);
                arm();
            }
        }
        if (interval_ == 0) stop();
        if (fired) (*fired)();
    }
    // Doesn't wait for a callback that is running: it may be the caller.
    void stop() {
        std::shared_ptr<PoolTimer> self;
        std::shared_ptr<Task> gone;                                // its captures go without the lock
        {
            Registry& r = registry();
            std::lock_guard lock(r.mutex);
            if (const auto it = r.timers.find(id_); it != r.timers.end()) { self = std::move(it->second); r.timers.erase(it); }
        }
        std::lock_guard lock(mutex_);
        gone = std::exchange(fired_, nullptr);
        if (const PTP_TIMER h = std::exchange(handle_, nullptr)) {
            SetThreadpoolTimer(h, nullptr, 0, 0);
            CloseThreadpoolTimer(h);
        }
    }

    std::mutex mutex_;
    By by_ = By::Awake;
    std::int64_t due_ = 0, interval_ = 0;
    DWORD leeway_ = 0;
    std::shared_ptr<Task> fired_;
    std::uintptr_t id_ = 0;
    PTP_TIMER handle_ = nullptr;
};

TimerToken once(Millis delay, Task fired) {
    const std::int64_t d = units(delay);
    return PoolTimer::start(PoolTimer::By::Awake, awakeNow() + d, 0, leewayOf(d), std::move(fired));
}

// Timers of the pool run at once and in any order. Those of one list call back one at a time, in the order they are due
// and of equal ones the older first: whichever comes takes all that are due along.
class TimerList : public std::enable_shared_from_this<TimerList> {
public:
    using By = PoolTimer::By;
    explicit TimerList(By by) : by_(by) {}
    std::int64_t now() const { return by_ == By::Awake ? awakeNow() : wallNow(); }
    TimerToken once(Millis delay, Task fired) {
        const std::int64_t d = units(delay);
        return start(now() + d, 0, leewayOf(d), std::move(fired));
    }
    TimerToken start(std::int64_t due, std::int64_t interval, DWORD leeway, Task fired) {
        std::unique_lock lock(mutex_);
        const std::uint64_t id = ++lastId_;
        entries_[id] = {due, interval, std::make_shared<Task>(std::move(fired)), {}};
        order_.emplace(due, id);
        lock.unlock();
        TimerToken timer = PoolTimer::start(by_, due, interval, leeway, [self = shared_from_this(), due] { self->takeDue(due); });
        lock.lock();
        if (const auto it = entries_.find(id); it != entries_.end()) it->second.timer = std::move(timer);
        lock.unlock();
        return TimerToken([self = shared_from_this(), id] { self->cancel(id); });
    }

private:
    struct Entry { std::int64_t due = 0, interval = 0; std::shared_ptr<Task> fired; TimerToken timer; };

    // reached: a time that has been, even if the wall clock was set back since.
    void takeDue(std::int64_t reached) {
        std::lock_guard turn(turn_);
        for (;;) {
            std::shared_ptr<Task> fired;
            Entry gone;                                            // goes without the lock
            {
                std::lock_guard lock(mutex_);
                const std::int64_t time = std::max(now(), reached);
                if (order_.empty() || order_.begin()->first > time) return;
                const std::uint64_t id = order_.begin()->second;
                order_.erase(order_.begin());
                const auto it = entries_.find(id);
                Entry& e = it->second;
                fired = e.fired;
                if (e.interval > 0) {                              // the same schedule as the pool timer's
                    e.due += e.interval * ((time - e.due) / e.interval + 1);
                    order_.emplace(e.due, id);
                } else {
                    gone = std::move(e);
                    entries_.erase(it);
                }
            }
            (*fired)();
        }
    }
    void cancel(std::uint64_t id) {
        Entry gone;                                                // goes without the lock
        std::lock_guard lock(mutex_);
        const auto it = entries_.find(id);
        if (it == entries_.end()) return;
        order_.erase({it->second.due, id});
        gone = std::move(it->second);
        entries_.erase(it);
    }

    const By by_;
    std::mutex turn_;                                              // held while calling back; taken before mutex_
    std::mutex mutex_;
    std::map<std::uint64_t, Entry> entries_;
    std::set<std::pair<std::int64_t, std::uint64_t>> order_;
    std::uint64_t lastId_ = 0;
};

// ---- Main thread

// Tasks wait here and one message each brings them to the main thread. The message loops of menus and modal windows
// deliver it too. A task that opens one doesn't hold up those behind it, since their message is posted before it runs.
//
// The system hands out posted messages before input, painting and its timers. So when tasks have had the thread for a slice
// and one of those is waiting, the next message comes a moment later.
class MainQueue : public std::enable_shared_from_this<MainQueue> {
public:
    static std::shared_ptr<MainQueue> make() {
        const auto q = std::make_shared<MainQueue>();
        HMODULE module = nullptr;                                  // of this DLL: each component has its own window class
        GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, reinterpret_cast<LPCWSTR>(&windowProc), &module);
        WNDCLASSEXW c{};
        c.cbSize = sizeof c;
        c.lpfnWndProc = windowProc;
        c.hInstance = module;
        c.lpszClassName = L"jl.Executor";
        RegisterClassExW(&c);                                      // fails for the second executor of a module, whose class is there already
        q->window_ = CreateWindowExW(0, c.lpszClassName, nullptr, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, module, nullptr);
        assert(q->window_);                                        // without it nothing would ever reach the main thread
        SetWindowLongPtrW(q->window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(new std::shared_ptr<MainQueue>(q)));
        return q;
    }
    DWORD thread() const { return thread_; }
    void post(Task t) {
        std::unique_lock lock(mutex_);
        if (!window_) return;                                      // closed: t goes with the lock released, as a parameter
        tasks_.push_back(std::move(t));
        wake();
    }
    // Tasks that are still waiting are dropped.
    void close() {
        HWND w;
        std::deque<Task> gone;
        TimerToken retry;
        {
            std::lock_guard lock(mutex_);
            w = std::exchange(window_, nullptr);
            gone = std::exchange(tasks_, {});
            retry = std::move(retry_);
        }
        if (!w) return;
        if (GetCurrentThreadId() == thread_) DestroyWindow(w);
        else PostMessageW(w, WM_CLOSE, 0, 0);                      // only its own thread can destroy a window
    }

private:
    static constexpr UINT kWake = WM_APP;
    static constexpr std::chrono::milliseconds kSlice{8};          // half a frame
    static LRESULT CALLBACK windowProc(HWND w, UINT message, WPARAM a, LPARAM b) {
        const auto held = reinterpret_cast<std::shared_ptr<MainQueue>*>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (message == kWake && held) {
            const std::shared_ptr<MainQueue> q = *held;            // the task may close the window
            q->runNext();
            return 0;
        }
        if (message == WM_NCDESTROY && held) {
            SetWindowLongPtrW(w, GWLP_USERDATA, 0);
            delete held;
        }
        return DefWindowProcW(w, message, a, b);
    }
    // With the lock held.
    void wake() {
        if (awake_ || tasks_.empty() || !window_) return;
        awake_ = PostMessageW(window_, kWake, 0, 0) != 0;
        if (!awake_ && !retry_) retry_ = wakeAfter(Millis(10));    // the thread's message queue is full
    }
    TimerToken wakeAfter(Millis delay) {
        return once(delay, [weak = weak_from_this()] {
            if (const auto q = weak.lock()) {
                TimerToken done;
                std::lock_guard lock(q->mutex_);
                done = std::move(q->retry_);
                if (std::exchange(q->resting_, false)) {
                    q->awake_ = false;
                    q->sliceStart_ = std::chrono::steady_clock::now();
                }
                q->wake();
            }
        });
    }
    // With the lock held, on the main thread. True: the others get it now.
    bool rest() {
        const auto now = std::chrono::steady_clock::now();
        if (now - lastEnd_ >= kSlice) sliceStart_ = now;           // they just had it
        if (now - sliceStart_ < kSlice || HIWORD(GetQueueStatus(QS_INPUT | QS_PAINT | QS_TIMER)) == 0) return false;
        resting_ = awake_ = true;                                  // a post meanwhile sends no message
        return true;
    }
    void runNext() {
        Task t;
        TimerToken old;                                            // goes without the lock
        {
            std::lock_guard lock(mutex_);
            awake_ = false;
            if (tasks_.empty()) return;
            if (rest()) {
                old = std::exchange(retry_, wakeAfter(Millis(1)));
                return;
            }
            t = std::move(tasks_.front());
            tasks_.pop_front();
            wake();
        }
        run(t);
        t = nullptr;
        std::lock_guard lock(mutex_);
        lastEnd_ = std::chrono::steady_clock::now();
    }

    const DWORD thread_ = GetCurrentThreadId();
    std::mutex mutex_;
    std::deque<Task> tasks_;
    HWND window_ = nullptr;
    bool awake_ = false;                                           // a message is on its way, or a rest is
    bool resting_ = false;
    std::chrono::steady_clock::time_point sliceStart_{}, lastEnd_{};
    TimerToken retry_;
};

bool isTracking(DWORD thread) {
    GUITHREADINFO info{};
    info.cbSize = sizeof info;
    if (!GetGUIThreadInfo(thread, &info)) return false;
    return info.hwndCapture || (info.flags & (GUI_INMENUMODE | GUI_POPUPMENUMODE | GUI_SYSTEMMENUMODE | GUI_INMOVESIZE)) != 0;
}

// A timer whose task runs on the main thread.
class MainTimer : public std::enable_shared_from_this<MainTimer> {
public:
    MainTimer(std::shared_ptr<MainQueue> main, std::shared_ptr<TimerList> list, Task t, bool repeats, WhileTracking w)
        : main_(std::move(main)), list_(std::move(list)), task_(std::make_shared<Task>(std::move(t))), repeats_(repeats), tracking_(w) {}

    TimerToken start(std::int64_t due, std::int64_t interval, DWORD leeway) {
        const auto self = shared_from_this();
        TimerToken timer = list_->start(due, interval, leeway, [self] { self->fired(); });
        {
            std::lock_guard lock(mutex_);
            timer_ = std::move(timer);
        }
        return TimerToken([self] { self->cancel(); });
    }

private:
    void fired() {
        {
            std::lock_guard lock(mutex_);
            if (posted_ || !task_) return;                         // main is behind: turns don't pile up
            posted_ = true;
        }
        main_->post([self = shared_from_this()] { self->turn(); });
    }
    void turn() {
        std::shared_ptr<Task> task;
        TimerToken old;
        {
            std::unique_lock lock(mutex_);
            posted_ = false;
            if (!task_ || busy_) return;                           // busy: the task itself is waiting in a modal loop
            if (tracking_ == WhileTracking::Wait && isTracking(main_->thread())) {
                // The system doesn't tell when a menu closes or a drag ends.
                posted_ = true;
                lock.unlock();
                TimerToken again = list_->once(Millis(30), [self = shared_from_this()] { self->main_->post([self] { self->turn(); }); });
                lock.lock();
                old = std::exchange(retry_, std::move(again));
                lock.unlock();
                return;
            }
            task = task_;
            if (!repeats_) task_ = nullptr;
            busy_ = true;
        }
        run(*task);
        std::lock_guard lock(mutex_);
        busy_ = false;
    }
    void cancel() {
        std::shared_ptr<Task> gone;                                // these three go without the lock
        TimerToken timer, retry;
        std::lock_guard lock(mutex_);
        gone = std::exchange(task_, nullptr);
        timer = std::move(timer_);
        retry = std::move(retry_);
    }

    const std::shared_ptr<MainQueue> main_;
    const std::shared_ptr<TimerList> list_;
    std::mutex mutex_;
    std::shared_ptr<Task> task_;
    const bool repeats_;
    const WhileTracking tracking_;
    bool posted_ = false, busy_ = false;
    TimerToken timer_, retry_;
};

// ---- The executor

struct PoolLane final : LaneHost {
    explicit PoolLane(Priority p) : priority(p) {}
    void start(Task t) override { submit(priority, std::move(t)); }
    TimerToken timer(Millis delay, Task fired) override { return timers->once(delay, std::move(fired)); }
    const Priority priority;
    const std::shared_ptr<TimerList> timers = std::make_shared<TimerList>(TimerList::By::Awake);
};

class WinExecutor final : public Executor {
public:
    ~WinExecutor() override { main_->close(); }
    bool onMain() const override { return GetCurrentThreadId() == main_->thread(); }
    void postMain(Task t) override { main_->post(std::move(t)); }
    void post(Priority p, Task t) override { submit(p, std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string, Priority p, int width) override { return std::make_shared<QueuedLane>(std::make_unique<PoolLane>(p), width); }
    TimerToken after(Millis delay, Task onMain, WhileTracking w) override {
        const std::int64_t d = units(delay);
        return timer(awake_, std::move(onMain), false, w)->start(awakeNow() + d, 0, leewayOf(d));
    }
    TimerToken every(Millis interval, Millis tolerance, Task onMain, WhileTracking w) override {
        const std::int64_t step = units(std::max(interval, Millis(1)));
        return timer(awake_, std::move(onMain), true, w)->start(awakeNow() + step, step, static_cast<DWORD>(std::clamp<Millis>(tolerance, Millis(0), std::chrono::hours(24)).count()));
    }
    TimerToken atWall(WallTime when, Task onMain) override {
        constexpr std::int64_t k1970 = 116444736000000000;         // in these units since 1601
        const std::int64_t now = wallNow();
        const std::int64_t micros = std::clamp<std::int64_t>(when.time_since_epoch().count(), -k1970 / 10, (now - k1970 + kFar) / 10);
        const std::int64_t due = k1970 + micros * 10;
        return timer(wall_, std::move(onMain), false, WhileTracking::Fire)->start(due, 0, leewayOf(std::max<std::int64_t>(due - now, 0)));
    }
    // The caller works too, so this ends even if the pool has no thread to spare.
    void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) override {
        if (n == 0) return;
        struct Shared {
            const std::function<void(std::size_t)>* body; std::size_t n;
            std::atomic<std::size_t> next = 0;
            std::mutex mutex; std::condition_variable changed; std::size_t done = 0;
            // One that comes late finds no index left, and doesn't touch the body, which is gone by then.
            void work() noexcept {
                std::size_t mine = 0;
                for (std::size_t i; (i = next.fetch_add(1)) < n; ++mine) (*body)(i);
                if (mine == 0) return;
                std::lock_guard lock(mutex);
                done += mine;
                if (done == n) changed.notify_all();
            }
        };
        const auto shared = std::make_shared<Shared>();
        shared->body = &body;
        shared->n = n;
        const std::size_t helpers = std::min<std::size_t>(n, std::max<DWORD>(GetActiveProcessorCount(ALL_PROCESSOR_GROUPS), 1)) - 1;
        for (std::size_t i = 0; i < helpers; ++i) submit(Priority::UserInitiated, [shared] { shared->work(); });
        shared->work();
        std::unique_lock lock(shared->mutex);
        shared->changed.wait(lock, [&] { return shared->done == n; });
    }
private:
    std::shared_ptr<MainTimer> timer(const std::shared_ptr<TimerList>& list, Task t, bool repeats, WhileTracking w) { return std::make_shared<MainTimer>(main_, list, std::move(t), repeats, w); }
    const std::shared_ptr<MainQueue> main_ = MainQueue::make();
    const std::shared_ptr<TimerList> awake_ = std::make_shared<TimerList>(TimerList::By::Awake), wall_ = std::make_shared<TimerList>(TimerList::By::Wall);
};
}
std::shared_ptr<Executor> makeExecutor() { return std::make_shared<WinExecutor>(); }
JL_END
