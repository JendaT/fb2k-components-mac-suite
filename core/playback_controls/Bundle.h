#pragma once
#include "common/Executor.h"

JL_COMPONENT_BEGIN(playback_controls)

// Many reports in a row, told once a moment after the first. Main thread.
class Bundle {
public:
    Bundle(std::shared_ptr<Executor> executor, Millis wait, std::function<void()> tell)
        : executor_(std::move(executor)), wait_(wait), tell_(std::move(tell)) {}
    void report() {
        if (timer_) return;
        timer_ = executor_->after(wait_, [this] {
            timer_.reset();
            tell_();
        });
    }
    void drop() { timer_.reset(); }                            // what was reported isn't told any more

private:
    std::shared_ptr<Executor> executor_;
    Millis wait_;
    std::function<void()> tell_;
    TimerToken timer_;
};

JL_COMPONENT_END
