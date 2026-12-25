//
//  TrackFeed.h
//  core/bpm
//
//  One decode of a track into its onset envelope and band energies, and the
//  Beat This! network's beats when its model is available: what both the
//  tempo estimate and the beat grid are computed from, so "Analyze BPM" and
//  the beat grid service share a single pass per track. Whoever decodes the
//  track hands its audio in, chunk by chunk.
//

#pragma once

#include "bpm/BeatGridAnalyzer.h"
#include "bpm/LogMelSpectrogram.h"
#include "bpm/MonoResampler.h"
#include "bpm/NetworkBeats.h"
#include "bpm/TempoEstimator.h"
#include "common/Base.h"
#include "common/DateTime.h"

#include <cstddef>
#include <functional>
#include <memory>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

struct DecodedTrack {
    std::vector<float> envelope;
    BandEnergies bands;
    double framesPerSecond = 0.0;
    double firstFrameSeconds = 0.0;
    double seconds = 0.0;           // decoded audio
    std::string problem;            // why nothing usable was decoded; empty on success
    bool networkRan = false;        // the network heard the whole track (its beats may still be none)
    RawBeats network;
    double networkSeconds = 0.0;    // spent in it, resampling and front end included
};

// The decoded audio on its way to the network: mono (channels averaged, as
// upstream does), 22.05 kHz as soxr resamples it, log-mel frames, chunks run
// as soon as they are complete
class NetworkFeed {
public:
    NetworkFeed(double rate, NetworkChunker::Runner run, const MakeRateConverter &makeConverter,
                std::shared_ptr<const Clock> clock);

    // Interleaved samples
    void add(const float *samples, size_t frames, unsigned channels);
    void add(const double *samples, size_t frames, unsigned channels);
    // The network's beats, or false when it failed somewhere
    bool finish(RawBeats &out, double &seconds);

private:
    template <typename Sample> void addSamples(const Sample *samples, size_t frames, unsigned channels);
    void feed(bool end);

    std::shared_ptr<const Clock> clock_;
    MonoResampler resampler_;
    LogMelSpectrogram mel_;
    NetworkChunker chunker_;
    std::vector<float> mono_, audio_;
    bool failed_ = false;
    double seconds_ = 0.0;
};

class TrackFeed {
public:
    // Called with the first chunk's rate; null: no network
    using MakeNetwork = std::function<std::unique_ptr<NetworkFeed>(double rate)>;

    // `lengthSeconds` is the track's length for share(), 0 or less when unknown
    TrackFeed(double lengthSeconds, MakeNetwork makeNetwork);

    // Interleaved samples. False: no more is wanted
    bool add(const float *samples, size_t frames, unsigned channels, unsigned rate);
    bool add(const double *samples, size_t frames, unsigned channels, unsigned rate);

    // Decoded share of the track, 0 while its length is unknown
    double share() const;

    // After the last chunk, once
    DecodedTrack finish();

private:
    template <typename Sample> bool addSamples(const Sample *samples, size_t frames, unsigned channels, unsigned rate);

    double length_;
    MakeNetwork makeNetwork_;
    std::unique_ptr<OnsetEnvelope> envelope_;
    std::unique_ptr<NetworkFeed> network_;
    unsigned rate_ = 0;
    std::string problem_;
};

// The track's grid from one decode: from the network's beats when it ran
// (no grid when it heard none), else from the classic tracker
BeatGrid analyseDecodedTrack(const DecodedTrack &track, const BeatGridHints &hints);

JL_COMPONENT_END
