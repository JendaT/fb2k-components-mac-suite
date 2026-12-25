//
//  Submitter.h
//  foo_jl_scrobble_mac
//
//  Sends the plays that wait in the queue, one batch at a time, and what is being played
//

#pragma once

#include "common/Collections.h"
#include "common/Log.h"
#include "scrobble/AuthFlow.h"
#include "scrobble/QueueStore.h"
#include "scrobble/ScrobblePolicy.h"
#include "scrobble/ScrobbleSettings.h"

JL_COMPONENT_BEGIN(scrobble)

enum class SubmitterState {
    Unauthenticated,                                // no session: plays only wait
    Idle,
    Processing,                                     // a request is on its way
    Sleeping,                                       // waits to try again
    Suspended,                                      // Last.fm refuses the API key: nothing more until the next start
    ShuttingDown,
    ShutDown
};

/// Main thread, except where it says otherwise
class Submitter {
public:
    Submitter(LastFmApi& api, AuthFlow& auth, QueueStore& queue, ScrobbleSettings& settings, std::shared_ptr<Clock> clock,
              std::shared_ptr<Executor> executor, std::shared_ptr<Log> log);

    // Each is told before the call that caused it returns
    ObserverList<> stateChanged;
    ObserverList<const LastFmReply::ScrobbleCounts&> scrobbled;
    ObserverList<const ApiError&, std::size_t> dropped;     // plays given up, and how many
    ObserverList<const Track*> nowPlayingChanged;           // null: nothing is

    SubmitterState state() const { return state_; }
    /// Accepted by Last.fm since the start
    std::int64_t sessionCount() const { return sessionCount_; }

    void start();
    /// Writes the queue before it returns
    void stop();
    void process();

    void submit(const Track& track);
    /// Only saves the play, before it returns: a request would not be answered before the process ends, and a play that is
    /// being sent isn't saved. It goes out after the next start. Any thread.
    void keepForNextStart(const Track& track);

    void sendNowPlaying(const Track& track);
    void clearNowPlaying() { nowPlayingChanged.notify(nullptr); }

private:
    void setState(SubmitterState state);
    void accountChanged();
    bool wants(const Track& track);
    void handleReply(const std::vector<Track>& batch, const ApiReply<LastFmReply::ScrobbleCounts>& reply);
    void handleError(const std::vector<Track>& batch, const ApiError& error);
    void sleep(Millis delay);

    LastFmApi& api_;
    AuthFlow& auth_;
    QueueStore& queue_;
    ScrobbleSettings& settings_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<Log> log_;

    SubmitterState state_ = SubmitterState::Unauthenticated;
    std::int64_t sessionCount_ = 0;
    TokenBucket requests_;
    double backoff_ = kScrobbleInitialBackoff;      // seconds
    TimerToken retryTimer_;
    std::uint64_t lastWait_ = 0;
    // Signing out and in doesn't stop a wait. It ends in the middle of the one that follows, and stop() leaves it too.
    std::vector<TimerToken> forgottenTimers_;
    ObserverList<>::Token accountToken_;
    LifeToken life_;
};

JL_COMPONENT_END
