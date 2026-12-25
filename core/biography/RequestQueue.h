#pragma once
#include "biography/ApiConstants.h"
#include "common/Collections.h"
#include "common/Executor.h"
#include <deque>
JL_COMPONENT_BEGIN(biography)
// Lets the requests to one service go in order, no faster than it allows. One that has waited 5 seconds goes anyway.
class RequestQueue : public std::enable_shared_from_this<RequestQueue> {
public:
    RequestQueue(std::shared_ptr<Lane> lane, std::shared_ptr<Clock> clock, RateLimit rate);
    // Go is called once, on the lane: with true when it is its turn, with false once it is cancelled.
    void post(CancelToken cancel, std::function<void(bool itsTurn)> go);
private:
    struct Waiting { CancelToken cancel; std::function<void(bool)> go; Millis waited{0}; };
    void next();

    const std::shared_ptr<Lane> lane_;
    const std::shared_ptr<Clock> clock_;
    // On the lane only.
    TokenBucket bucket_;
    std::deque<Waiting> waiting_;
    TimerToken timer_;
};
JL_COMPONENT_END
