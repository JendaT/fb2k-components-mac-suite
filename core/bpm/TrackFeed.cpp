//
//  TrackFeed.cpp
//  core/bpm
//

#include "bpm/TrackFeed.h"

#include <algorithm>
#include <chrono>
#include <cstdint>

JL_COMPONENT_BEGIN(bpm)

namespace {

// Guard against inputs that never end; a single BPM for hours of audio would
// be meaningless anyway.
constexpr double kMaxDecodeSeconds = 3.0 * 3600.0;

} // namespace

NetworkFeed::NetworkFeed(double rate, NetworkChunker::Runner run, const MakeRateConverter &makeConverter,
                         std::shared_ptr<const Clock> clock)
    : clock_(std::move(clock)), resampler_(rate, makeConverter), chunker_(kMelBands, std::move(run)) {}

template <typename Sample> void NetworkFeed::addSamples(const Sample *samples, size_t frames, unsigned channels) {
    if (failed_) return;
    const MonoTime started = clock_->continuous();
    mono_.resize(frames);
    for (size_t i = 0; i < frames; i++) {
        double sum = 0.0;
        for (unsigned c = 0; c < channels; c++) sum += samples[i * channels + c];
        mono_[i] = static_cast<float>(sum / channels);
    }
    audio_.clear();
    resampler_.process(mono_.data(), frames, audio_);
    feed(false);
    seconds_ += std::chrono::duration<double>(clock_->continuous() - started).count();
}

void NetworkFeed::add(const float *samples, size_t frames, unsigned channels) { addSamples(samples, frames, channels); }
void NetworkFeed::add(const double *samples, size_t frames, unsigned channels) { addSamples(samples, frames, channels); }

bool NetworkFeed::finish(RawBeats &out, double &seconds) {
    const MonoTime started = clock_->continuous();
    if (!failed_) {
        audio_.clear();
        resampler_.finish(audio_);
        feed(true);
    }
    failed_ = failed_ || !chunker_.finish();
    if (!failed_) out = networkBeats(chunker_.beatLogits(), chunker_.downbeatLogits());
    seconds_ += std::chrono::duration<double>(clock_->continuous() - started).count();
    seconds = seconds_;
    return !failed_;
}

void NetworkFeed::feed(bool end) {
    if (!resampler_.ok()) {
        failed_ = true;
        return;
    }
    mel_.add(audio_.data(), audio_.size());
    if (end) mel_.finish();
    const std::vector<float> frames = mel_.take();
    if (!frames.empty() && !chunker_.add(frames.data(), static_cast<std::int64_t>(frames.size() / kMelBands))) failed_ = true;
}

TrackFeed::TrackFeed(double lengthSeconds, MakeNetwork makeNetwork)
    : length_(lengthSeconds), makeNetwork_(std::move(makeNetwork)) {}

template <typename Sample>
bool TrackFeed::addSamples(const Sample *samples, size_t frames, unsigned channels, unsigned rate) {
    if (!envelope_) {
        rate_ = rate;
        envelope_ = std::make_unique<OnsetEnvelope>(rate);
        if (makeNetwork_) network_ = makeNetwork_(rate);
    } else if (rate != rate_) {
        problem_ = "Sample rate changes within the track";
        return false;
    }
    envelope_->addInterleaved(samples, frames, channels);
    if (network_) network_->add(samples, frames, channels);
    return !(envelope_->secondsAdded() > kMaxDecodeSeconds);
}

bool TrackFeed::add(const float *samples, size_t frames, unsigned channels, unsigned rate) {
    return addSamples(samples, frames, channels, rate);
}
bool TrackFeed::add(const double *samples, size_t frames, unsigned channels, unsigned rate) {
    return addSamples(samples, frames, channels, rate);
}

double TrackFeed::share() const {
    return envelope_ && length_ > 0.0 ? std::min(1.0, envelope_->secondsAdded() / length_) : 0.0;
}

DecodedTrack TrackFeed::finish() {
    DecodedTrack out;
    out.problem = envelope_ ? problem_ : "No audio decoded";
    if (!out.problem.empty()) return out;
    if (network_) out.networkRan = network_->finish(out.network, out.networkSeconds);
    out.envelope = envelope_->values();
    out.bands = envelope_->bands();
    out.framesPerSecond = envelope_->framesPerSecond();
    out.firstFrameSeconds = envelope_->firstFrameSeconds();
    out.seconds = envelope_->secondsAdded();
    return out;
}

BeatGrid analyseDecodedTrack(const DecodedTrack &track, const BeatGridHints &hints) {
    if (track.networkRan) {
        return analyseNetworkBeatGrid(track.network, track.envelope, track.bands, track.framesPerSecond,
                                      track.firstFrameSeconds, track.seconds);
    }
    return analyseBeatGrid(track.envelope, track.bands, track.framesPerSecond, track.firstFrameSeconds, track.seconds,
                           hints);
}

JL_COMPONENT_END
