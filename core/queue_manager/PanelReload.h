#pragma once
#include "common/Executor.h"
JL_COMPONENT_BEGIN(queue_manager)

// When a panel reads the queue again. One per panel, main thread.
class PanelReload {
public:
    // A rebuild of the queue is one change per entry: whatever comes within this time after the last one is one reload.
    static constexpr Millis kDelay{50};

    PanelReload(std::shared_ptr<Executor> executor, std::function<void()> reload) : executor_(std::move(executor)), reload_(std::move(reload)) {}

    // To be called at the change itself, not later: foobar2000 reports the steps of the panel's own rebuild before
    // rebuild() returns, and only then can they be told from others. The reload waits while a menu is open or a drag goes on.
    void queueChanged();

    // Runs change, whose steps this panel leaves out, then reloads at once. If change throws, failed is called and the
    // panel goes on as usual.
    void rebuild(const std::function<void()>& change, const std::function<void()>& failed);

    // For good: the panel stays as it is, whatever comes. foobar2000 quits.
    void stop();

private:
    std::shared_ptr<Executor> executor_;
    std::function<void()> reload_;
    bool rebuilding_ = false, stopped_ = false;
    TimerToken timer_;
};

JL_COMPONENT_END
