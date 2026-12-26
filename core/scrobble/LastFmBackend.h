//
//  LastFmBackend.h
//  foo_jl_scrobble_mac
//
//  Submits over the Last.fm protocol, to Last.fm or a GNU FM server
//

#pragma once

#include "scrobble/Backend.h"
#include "scrobble/LastFmApi.h"

JL_COMPONENT_BEGIN(scrobble)

class LastFmBackend final : public Backend {
public:
    explicit LastFmBackend(std::shared_ptr<Clock> clock) : clock_(std::move(clock)) {}

    /// Set before the account is connected. Has to outlive the requests that it was given.
    void setApi(LastFmApi& api) { api_ = &api; }

    std::size_t maxBatch() const override { return LastFm::kMaxScrobblesPerBatch; }
    void submit(const std::vector<Track>& tracks, SubmitDone done) override {
        api_->scrobble(tracks, [done = std::move(done)](const ApiReply<LastFmReply::ScrobbleCounts>& reply) {
            done(reply.error ? SubmitResult::ofLastFmError(*reply.error) : SubmitResult::acceptedCount(reply.value.accepted, reply.value.ignored));
        });
    }
    void sendNowPlaying(const Track& track, SubmitDone done) override {
        api_->sendNowPlaying(track, clock_->wall(), [done = std::move(done)](const ApiReply<bool>& reply) {
            done(reply.error ? SubmitResult::ofLastFmError(*reply.error) : SubmitResult::acceptedCount(0, 0));
        });
    }

private:
    std::shared_ptr<Clock> clock_;
    LastFmApi* api_ = nullptr;
};

JL_COMPONENT_END
