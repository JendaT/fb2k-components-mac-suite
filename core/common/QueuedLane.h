#pragma once
#include "common/Executor.h"
JL_BEGIN
struct LaneHost {                                                  // what a platform supplies to a QueuedLane; any thread
    virtual ~LaneHost() = default;
    virtual void start(Task t) = 0;                                // runs t once on a worker thread, never inside the call
    virtual void sync(const Task& body) { body(); }                // runs body at once on this thread; an adapter may lend this thread's priority to what start() was given
    virtual TimerToken timer(Millis delay, Task fired) = 0;        // fired is short, runs on any thread, never inside the call
};
// The rules of a Lane, kept in one place so that every platform and the test executor follow the same ones:
// - A task and what it captured are gone before the lane counts as idle. One that throws ends the program.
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
