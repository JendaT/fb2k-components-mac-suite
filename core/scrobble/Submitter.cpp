//
//  Submitter.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/Submitter.h"

JL_COMPONENT_BEGIN(scrobble)

// A wrong address or a blocked key rarely fixes itself, but it can
static constexpr Millis kPausedRetryInterval = std::chrono::minutes(30);

// Failures in a row before a batch is taken apart: one track may be what the server can't store
static constexpr std::size_t kFailuresBeforeSplit = 5;

static Millis millis(double seconds) { return std::chrono::duration_cast<Millis>(std::chrono::duration<double>(seconds)); }

Submitter::Submitter(Backend& backend, QueueStore& queue, TokenBucket requests, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, Events events)
    : backend_(backend), queue_(queue), requests_(std::move(requests)), clock_(std::move(clock)), executor_(std::move(executor)), events_(std::move(events)) {}

// State

void Submitter::setState(SubmitterState state) {
    if (state_ == state) return;
    state_ = state;
    events_.stateChanged();
}

void Submitter::setConnection(Connection connection) {
    connection_.store(connection);
    if (state_ == SubmitterState::Stopped) return;

    ++generation_;
    wakeTimer_.reset();
    singlesLeft_ = 0;
    batchFailures_ = 0;
    backoff_ = kScrobbleInitialBackoff;
    if (connection == Connection::Active) lastError_.reset();
    state_ = SubmitterState::Idle;
    events_.stateChanged();
    process();
}

void Submitter::sleep(Millis delay, SubmitterState state) {
    // First, since whoever is told of the state may set the connection
    wakeTimer_ = executor_->after(delay, [this] {
        wakeTimer_.reset();
        if (state_ != SubmitterState::Sleeping && state_ != SubmitterState::Paused) return;
        setState(SubmitterState::Idle);
        process();
    });
    setState(state);
}

// Queue

bool Submitter::enqueue(const Track& track) {
    const std::int64_t now = wholeSeconds(clock_->wall());
    if (!track.isValid(now) || connection() == Connection::None || queue_.isDuplicate(track)) return false;
    Track queued = track;
    queued.queuedTime = now;
    queue_.enqueue(queued);
    return true;
}

void Submitter::submit(const Track& track) {
    if (enqueue(track)) process();
}

void Submitter::keepForNextStart(const Track& track) {
    if (enqueue(track)) queue_.saveNow();
}

void Submitter::discardQueue() {
    queue_.discardAll();
    singlesLeft_ = 0;
}

void Submitter::stop() {
    setState(SubmitterState::Stopped);
    queue_.saveNow();
}

// Submission

void Submitter::process() {
    for (;;) {
        if (connection() != Connection::Active || state_ != SubmitterState::Idle || queue_.pendingCount() == 0) return;

        const WallTime now = clock_->wall();
        if (!requests_.tryTake(now)) {
            sleep(requests_.waitFor(now), SubmitterState::Sleeping);
            return;
        }
        std::vector<Track> batch = withoutExpired(queue_.dequeue(singlesLeft_ > 0 ? 1 : std::max<std::size_t>(backend_.maxBatch(), 1)));
        if (batch.empty()) continue;                // everything in it was too old

        setState(SubmitterState::Processing);
        const auto tracks = std::make_shared<const std::vector<Track>>(std::move(batch));
        backend_.submit(*tracks, life_.guard([this, tracks, generation = generation_](const SubmitResult& result) { handleResult(result, *tracks, generation); }));
        return;
    }
}

/// Drops plays the service can no longer take
std::vector<Track> Submitter::withoutExpired(std::vector<Track> batch) {
    if (backend_.maxTrackAge() <= 0) return batch;

    // From when it was queued, not from its start: it may have been paused
    const double oldest = unixSeconds(clock_->wall()) - backend_.maxTrackAge();
    std::vector<Track> usable, expired;
    for (Track& track : batch) (static_cast<double>(track.queuedTime) < oldest ? expired : usable).push_back(std::move(track));
    if (!expired.empty()) {
        queue_.markSubmitted(expired);
        events_.dropped(expired.size(), std::nullopt);
    }
    return usable;
}

void Submitter::handleResult(SubmitResult result, const std::vector<Track>& batch, std::uint64_t generation) {
    using Outcome = SubmitResult::Outcome;
    // Find the rejected play instead of discarding the others with it
    if (result.outcome == Outcome::Drop && batch.size() > 1) result = SubmitResult::failed(Outcome::Split, result.error);

    const bool settled = result.outcome == Outcome::Accepted || result.outcome == Outcome::Drop;
    if (settled) queue_.markSubmitted(batch);
    // The track itself may be the problem: let the others go first
    else if (batch.size() == 1 && result.outcome == Outcome::Retry && result.serverAnswered()) queue_.requeueLast(batch);
    else queue_.requeue(batch);

    if (result.outcome == Outcome::Accepted) {
        sessionCount_ += result.accepted;
        events_.accepted(result.accepted, result.ignored);
    } else if (result.outcome == Outcome::Drop) {
        events_.dropped(batch.size(), result.error);
    }

    if (state_ == SubmitterState::Stopped) {
        queue_.saveNow();
        return;
    }
    if (generation != generation_) {
        process();
        return;
    }

    if (settled) {
        if (singlesLeft_ > 0) --singlesLeft_;
        batchFailures_ = 0;
        backoff_ = kScrobbleInitialBackoff;
    }
    lastError_ = result.error;

    switch (result.outcome) {
        case Outcome::Accepted:
        case Outcome::Drop:
            setState(SubmitterState::Idle);
            process();
            return;

        case Outcome::Split:
            if (batch.size() > 1) {
                singlesLeft_ = batch.size();
                setState(SubmitterState::Idle);
                process();
                return;
            }
            [[fallthrough]];                        // nothing to split; don't resend in a tight loop

        case Outcome::Retry: {
            if (batch.size() > 1 && result.serverAnswered() && ++batchFailures_ >= kFailuresBeforeSplit) {
                batchFailures_ = 0;
                singlesLeft_ = batch.size();
            }
            const double wait = std::max(backoff_, result.retryAfter);
            backoff_ = ScrobbleNextBackoff(backoff_);
            sleep(millis(wait), SubmitterState::Sleeping);
            return;
        }

        case Outcome::Pause:
            sleep(kPausedRetryInterval, SubmitterState::Paused);
            return;

        case Outcome::NeedsSignIn:
            credentialsRejected(result.error);
            return;
    }
}

void Submitter::credentialsRejected(const std::optional<ApiError>& error) {
    setConnection(Connection::NeedsSignIn);
    lastError_ = error;
    events_.needsSignIn();
}

// Now Playing

void Submitter::sendNowPlaying(const Track& track) {
    if (!track.isValid(wholeSeconds(clock_->wall())) || connection() != Connection::Active) return;
    if (state_ == SubmitterState::Paused || state_ == SubmitterState::Stopped) return;

    backend_.sendNowPlaying(track, life_.guard([this, generation = generation_](const SubmitResult& result) {
        // Only rejected credentials matter: Now Playing is never retried
        if (generation == generation_ && result.outcome == SubmitResult::Outcome::NeedsSignIn) credentialsRejected(result.error);
    }));
}

JL_COMPONENT_END
