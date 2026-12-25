#include "biography/RequestQueue.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr Millis kLook{100};                                       // how often a waiting request looks whether it is cancelled
constexpr Millis kLongestWait{5000};
}

RequestQueue::RequestQueue(std::shared_ptr<Lane> lane, std::shared_ptr<Clock> clock, RateLimit rate)
    : lane_(std::move(lane)), clock_(std::move(clock)), bucket_(rate.perSecond, rate.burst, clock_->wall()) {}

void RequestQueue::post(CancelToken cancel, std::function<void(bool)> go) {
    lane_->post([self = shared_from_this(), cancel = std::move(cancel), go = std::move(go)]() mutable {
        self->waiting_.push_back({std::move(cancel), std::move(go)});
        if (self->waiting_.size() == 1) self->next();              // else the one before it goes on
    });
}

void RequestQueue::next() {
    while (!waiting_.empty()) {
        Waiting& first = waiting_.front();
        const bool cancelled = first.cancel.cancelled();
        if (!cancelled && !bucket_.tryTake(clock_->wall()) && first.waited < kLongestWait) {
            const Millis wait = std::clamp(bucket_.waitFor(clock_->wall()), Millis(1), kLook);
            first.waited += wait;
            timer_ = lane_->after(wait, [self = shared_from_this()] { self->next(); });
            return;
        }
        const auto go = std::move(first.go);
        waiting_.pop_front();
        go(!cancelled);
    }
}
JL_COMPONENT_END
