#pragma once
#include "biography/ApiConstants.h"
#include "common/Collections.h"
#include "common/Http.h"
#include <deque>
JL_COMPONENT_BEGIN(biography)
// How often a busy service (429, 503) or a lost connection is asked, and how long to wait in between: the first time this long,
// then twice as long each time, or as long as the service says.
struct RetryRule {
    int tries = 3;
    Millis first{1500}, longest{15000};
    Millis leastIfBusy{0};                                         // unless the service says how long
    int triesIfTold = 0;                                           // more tries for a service that says how long
};
bool isBusy(const HttpResponse& response);
std::optional<Millis> retryAfter(const HttpResponse& response, WallTime now);   // what it says, in seconds or as a date
struct Retry {
    Millis hold{0};                                                // nobody should ask before that. longest at most, since others wait behind it
    bool again = false;                                            // whether this request is worth another try then
};
Retry retry(const RetryRule& rule, int tries, const Result<HttpResponse>& answer, WallTime now);   // after so many tries, 1 or more

// Lets the requests to one service go in order, no faster than it allows.
class RequestQueue : public std::enable_shared_from_this<RequestQueue> {
public:
    RequestQueue(std::shared_ptr<Lane> lane, std::shared_ptr<Clock> clock, RateLimit rate);
    // Go is called once, on the lane: with true when it is its turn, with false once it is cancelled.
    void post(CancelToken cancel, std::function<void(bool itsTurn)> go);
    void hold(Millis wait);                                        // nobody goes before that. For those who wait and those posted after this
private:
    struct Waiting { CancelToken cancel; std::function<void(bool)> go; };
    void next();
    WallTime now() const { return WallTime(std::chrono::duration_cast<WallTime::duration>(clock_->awake())); }   // never set back

    const std::shared_ptr<Lane> lane_;
    const std::shared_ptr<Clock> clock_;
    // On the lane only.
    TokenBucket bucket_;
    WallTime heldUntil_{};
    std::deque<Waiting> waiting_;
    TimerToken timer_;
};
JL_COMPONENT_END
