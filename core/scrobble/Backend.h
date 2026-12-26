//
//  Backend.h
//  foo_jl_scrobble_mac
//
//  One service's protocol, as the Submitter uses it
//

#pragma once

#include <algorithm>

#include "scrobble/ScrobblePolicy.h"
#include "scrobble/Track.h"

JL_COMPONENT_BEGIN(scrobble)

struct SubmitResult {
    enum class Outcome {
        Accepted,                                   // the server has the whole batch
        Retry,                                      // transient: keep the batch, back off
        Split,                                      // one track spoils the batch: resend one by one
        Drop,                                       // permanently rejected: discard (a batch is split first)
        NeedsSignIn,                                // credentials rejected: keep, wait for the user
        Pause                                       // service or address unusable: keep, stop calling
    } outcome = Outcome::Retry;
    std::int64_t accepted = 0;
    std::int64_t ignored = 0;
    double retryAfter = 0;                          // seconds the server asked us to wait; 0 when it didn't say
    std::optional<ApiError> error;

    static SubmitResult acceptedCount(std::int64_t accepted, std::int64_t ignored) { return {Outcome::Accepted, accepted, ignored, 0, {}}; }
    static SubmitResult failed(Outcome outcome, std::optional<ApiError> error) { return {outcome, 0, 0, 0, std::move(error)}; }
    /// Outcome for an error from the Last.fm protocol
    static SubmitResult ofLastFmError(const ApiError& error) {
        switch (ScrobbleActionForError(error)) {
            case ScrobbleErrorActionReauth: return failed(Outcome::NeedsSignIn, error);
            case ScrobbleErrorActionSuspend: return failed(Outcome::Pause, error);
            case ScrobbleErrorActionRetry: return failed(Outcome::Retry, error);
            case ScrobbleErrorActionDrop: break;
        }
        return failed(Outcome::Drop, error);
    }

    /// The server gave an error itself, so the track may be the problem
    bool serverAnswered() const { return error && error->source != ApiError::Source::Network; }
};
using SubmitDone = std::function<void(const SubmitResult&)>;

/// Main thread, and so are the answers. Each is given once.
struct Backend {
    virtual ~Backend() = default;
    virtual std::size_t maxBatch() const = 0;
    /// Plays queued longer than this (seconds) can't be submitted; 0 for no limit
    virtual double maxTrackAge() const { return 0; }
    virtual void submit(const std::vector<Track>& tracks, SubmitDone done) = 0;
    virtual void sendNowPlaying(const Track& track, SubmitDone done) = 0;
};

JL_COMPONENT_END
