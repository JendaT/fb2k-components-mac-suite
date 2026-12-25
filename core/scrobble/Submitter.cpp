//
//  Submitter.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/Submitter.h"

#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)

Submitter::Submitter(LastFmApi& api, AuthFlow& auth, QueueStore& queue, ScrobbleSettings& settings, std::shared_ptr<Clock> clock,
                     std::shared_ptr<Executor> executor, std::shared_ptr<Log> log)
    : api_(api), auth_(auth), queue_(queue), settings_(settings), clock_(std::move(clock)), executor_(std::move(executor)), log_(std::move(log)),
      requests_(LastFm::kTokensPerSecond, LastFm::kBurstCapacity, clock_->wall()),
      accountToken_(auth_.changed.add([this] { accountChanged(); })) {}

void Submitter::setState(SubmitterState state) {
    if (state_ == state) return;
    state_ = state;
    stateChanged.notify();
}

void Submitter::accountChanged() {
    if (!auth_.isAuthenticated()) {
        setState(SubmitterState::Unauthenticated);
    } else if (state_ == SubmitterState::Unauthenticated) {
        setState(SubmitterState::Idle);
        process();
    }
}

void Submitter::start() {
    queue_.load();
    auth_.loadStoredSession();
    if (!auth_.isAuthenticated()) {
        setState(SubmitterState::Unauthenticated);
        return;
    }
    // A saved queue may be on its way by now, sent by accountChanged(): then a second batch can go out beside it
    setState(SubmitterState::Idle);
    auth_.validate(life_.guard([this](bool valid) {
        if (valid) process();
    }));
}

void Submitter::stop() {
    setState(SubmitterState::ShuttingDown);
    retryTimer_.reset();
    queue_.saveNow();
    setState(SubmitterState::ShutDown);
}

bool Submitter::wants(const Track& track) {
    return track.isValid(wholeSeconds(clock_->wall())) && settings_.get(Settings::kScrobbling) && !queue_.isDuplicate(track);
}

void Submitter::submit(const Track& track) {
    if (!wants(track)) return;
    queue_.enqueue(track);
    process();
}

void Submitter::keepForNextStart(const Track& track) {
    if (!wants(track)) return;
    queue_.enqueue(track);
    queue_.saveNow();
}

void Submitter::process() {
    if (state_ != SubmitterState::Idle) return;

    const WallTime now = clock_->wall();
    if (!requests_.tryTake(now)) {
        sleep(requests_.waitFor(now));
        return;
    }
    std::vector<Track> batch = queue_.dequeue(LastFm::kMaxScrobblesPerBatch);
    if (batch.empty()) return;

    setState(SubmitterState::Processing);
    const auto tracks = std::make_shared<const std::vector<Track>>(std::move(batch));
    api_.scrobble(*tracks, life_.guard([this, tracks](const ApiReply<LastFmReply::ScrobbleCounts>& reply) { handleReply(*tracks, reply); }));
}

// Doesn't look at the state: a reply that comes after stop() or a sign-out starts the work again
void Submitter::handleReply(const std::vector<Track>& batch, const ApiReply<LastFmReply::ScrobbleCounts>& reply) {
    if (reply.error) {
        handleError(batch, *reply.error);
        return;
    }
    backoff_ = kScrobbleInitialBackoff;
    sessionCount_ += reply.value.accepted;
    queue_.markSubmitted(batch);
    scrobbled.notify(reply.value);
    setState(SubmitterState::Idle);
    process();
}

void Submitter::handleError(const std::vector<Track>& batch, const ApiError& error) {
    // Drop is for all that isn't Last.fm's own error, no connection too
    const ScrobbleErrorAction action =
        error.source == ApiError::Source::LastFm ? ScrobbleActionForErrorCode(static_cast<LastFmErrorCode>(error.code)) : ScrobbleErrorActionDrop;
    switch (action) {
        case ScrobbleErrorActionReauth:
            auth_.signOut();
            setState(SubmitterState::Unauthenticated);
            queue_.requeue(batch);
            return;
        case ScrobbleErrorActionSuspend:
            setState(SubmitterState::Suspended);
            queue_.requeue(batch);
            return;
        case ScrobbleErrorActionRetry:
            queue_.requeue(batch);
            sleep(std::chrono::duration_cast<Millis>(std::chrono::duration<double>(backoff_)));
            backoff_ = ScrobbleNextBackoff(backoff_);
            return;
        case ScrobbleErrorActionDrop:
            queue_.markSubmitted(batch);
            dropped.notify(error, batch.size());
            setState(SubmitterState::Idle);
            process();
            return;
    }
}

void Submitter::sleep(Millis delay) {
    setState(SubmitterState::Sleeping);
    if (retryTimer_) forgottenTimers_.push_back(std::move(retryTimer_));
    retryTimer_ = executor_->after(delay, [this, wait = ++lastWait_] {
        if (wait == lastWait_) retryTimer_.reset();
        setState(SubmitterState::Idle);
        process();
    }, WhileTracking::Wait);
}

void Submitter::sendNowPlaying(const Track& track) {
    const WallTime now = clock_->wall();
    if (!track.isValid(wholeSeconds(now))) {
        log_->line("Now Playing: invalid track");
        return;
    }
    if (!settings_.get(Settings::kNowPlaying)) {
        log_->line("Now Playing: disabled in settings");
        return;
    }
    if (!auth_.isAuthenticated()) {
        log_->line("Now Playing: not authenticated");
        return;
    }
    nowPlayingChanged.notify(&track);               // the widget doesn't wait for Last.fm
    log_->line("Sending Now Playing to API: " + track.artist + " - " + track.title);
    api_.sendNowPlaying(track, now, life_.guard([this](const ApiReply<bool>& reply) {
        if (reply.value) {
            log_->line("Now Playing: success");
        } else if (reply.error) {
            log_->line("Now Playing error: " + reply.error->message);
            if (requiresReauth(*reply.error)) auth_.signOut();
        }
    }));
}

JL_COMPONENT_END
