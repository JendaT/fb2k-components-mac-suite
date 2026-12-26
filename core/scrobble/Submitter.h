//
//  Submitter.h
//  foo_jl_scrobble_mac
//
//  Sends the plays that wait in one service's queue, one batch at a time, and what is being played
//

#pragma once

#include <atomic>

#include "common/Collections.h"
#include "scrobble/Backend.h"
#include "scrobble/QueueStore.h"

JL_COMPONENT_BEGIN(scrobble)

/// Whether the user has connected the service. The numbers are stored.
enum class Connection : std::int64_t {
    None = 0,                                       // not connected: plays are not queued
    NeedsSignIn = 1,                                // credentials rejected: plays are queued
    Active = 2                                      // plays are queued and submitted
};

enum class SubmitterState {
    Idle,
    Processing,                                     // a batch is on its way
    Sleeping,                                       // waits to try again
    Paused,                                         // unusable; tried again every 30 minutes
    Stopped                                         // shutting down
};

/// Main thread, except where it says otherwise
class Submitter {
public:
    struct Events {
        std::function<void()> stateChanged;
        std::function<void(std::int64_t accepted, std::int64_t ignored)> accepted;
        /// The service rejected the credentials; the connection is NeedsSignIn already
        std::function<void()> needsSignIn;
        /// Without an error they were too old
        std::function<void(std::size_t count, const std::optional<ApiError>& error)> dropped;
    };
    Submitter(Backend& backend, QueueStore& queue, TokenBucket requests, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, Events events);

    SubmitterState state() const { return state_; }
    const std::optional<ApiError>& lastError() const { return lastError_; }
    /// Accepted by the service since the start
    std::int64_t sessionCount() const { return sessionCount_; }

    /// Any thread
    Connection connection() const { return connection_.load(); }
    /// Even to the same value, it starts a new connection: a reply to an earlier request then only settles its own tracks
    void setConnection(Connection connection);

    /// Ignored when not connected or a duplicate
    void submit(const Track& track);
    /// Only saves the play, before it returns: a request would not be answered before the process ends. It goes out after
    /// the next start. Any thread.
    void keepForNextStart(const Track& track);
    void process();
    void sendNowPlaying(const Track& track);

    /// Forgets everything queued, the batch that is being sent too
    void discardQueue();
    /// Writes the queue before it returns
    void stop();

private:
    void setState(SubmitterState state);
    bool enqueue(const Track& track);
    std::vector<Track> withoutExpired(std::vector<Track> batch);
    void handleResult(SubmitResult result, const std::vector<Track>& batch, std::uint64_t generation);
    void credentialsRejected(const std::optional<ApiError>& error);
    void sleep(Millis delay, SubmitterState state);

    Backend& backend_;
    QueueStore& queue_;
    TokenBucket requests_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Executor> executor_;
    Events events_;

    SubmitterState state_ = SubmitterState::Idle;
    std::atomic<Connection> connection_ = Connection::None;
    std::optional<ApiError> lastError_;
    std::int64_t sessionCount_ = 0;
    double backoff_ = kScrobbleInitialBackoff;      // seconds
    std::uint64_t generation_ = 0;                  // of the connection: replies carry the one they started with
    std::size_t batchFailures_ = 0;                 // answered with an error, in a row
    std::size_t singlesLeft_ = 0;                   // tracks still to send one by one after a split
    TimerToken wakeTimer_;
    LifeToken life_;
};

JL_COMPONENT_END
