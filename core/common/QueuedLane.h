#pragma once
#include "common/Executor.h"
JL_BEGIN
struct LaneHost {                                                  // what a platform supplies to a QueuedLane; any thread
    virtual ~LaneHost() = default;
    virtual void start(Task t) = 0;                                // runs t once on a worker thread, never inside the call
    virtual void run(Task& t) { t(); t = nullptr; }                // one task of the lane, and the end of what it captured. An adapter may add what its platform wants around each
    virtual void sync(const Task& body) { body(); }                // runs body on this thread. An adapter may first wait for what start() was given before, to lend it this thread's priority
    virtual TimerToken timer(Millis delay, Task fired) = 0;        // fired is short, runs on any thread, never inside the call; those of one host one at a time, in the order they are due
};
// The rules of a Lane, kept in one place so that every platform and the test executor follow the same ones:
// - A task and what it captured are gone before the lane counts as idle. One that throws ends the program.
// - A thread in runAndWait runs its own task and no other: workers run those before it.
// - Tasks already posted still run after the last reference to the lane is dropped, unless it is suspended.
class QueuedLane final : public Lane {
public:
    QueuedLane(std::unique_ptr<LaneHost> host, int width);
    void post(Task t) override;
    void runAndWait(Task t) override;
    [[nodiscard]] TimerToken after(Millis delay, Task t) override;
    void dropPending() override;
    void suspend() override;
    void resume() override;
    bool waitIdle(Millis limit) override;
private:
    struct State;
    std::shared_ptr<State> state_;
};
JL_END
