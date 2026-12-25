//
//  TrackFeatureAnalyzer.h
//  foo_wave_seekbar_mac
//
//  Gathers TrackFeatures, what the GPU designs know about a track, from a
//  streaming decode: spectra 60 times a second and three times a column, then
//  onsets, tempo, self-similarity and sections over the whole track. Works in
//  seconds and Hz, so any sample rate gives the same picture. A track can be
//  split into segments analysed by separate decoders.
//  C++ and Accelerate, no foobar2000 SDK or Cocoa.
//

#pragma once

#include "wave_seekbar/TrackFeatures.h"
#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// Sums over one column of the declared length, joined across segments
struct FeatureColumn {
    float min[2] = { 0.0f, 0.0f }, max[2] = { 0.0f, 0.0f };
    double sumSq[2] = {}, sumLR = 0.0;
    uint64_t frames = 0;
    uint32_t spectra = 0;
    float bands[kSpecBands] = {};
    double chroma[kChromaBands] = {};
    double centroid = 0.0, magnitude = 0.0, logMagnitude = 0.0;
    uint64_t bins = 0;

    void add(const FeatureColumn& other);
};

// What one segment gathered. Fine frame i is centred on i / kFineRate seconds.
struct FeaturePart {
    uint32_t sampleRate = 0;
    uint64_t expectedFrames = 0;        // the column grid's length
    uint64_t start = 0, frames = 0;     // the audio counted
    size_t firstFine = 0;
    std::vector<float> bass, mid, high, flux;   // per fine frame, not normalised
    size_t pool = 1;                    // fine frames in one row of fineSpec
    size_t firstRow = 0;
    std::vector<uint8_t> fineSpec;      // rows of kFineBands
    size_t firstColumn = 0;
    std::vector<FeatureColumn> columns;
    bool failed = false;                // unusable rate or length, or far past the declared length
};

// What each source channel adds to the left and right of the stereo analysed:
// mono on both, stereo as it is, wider sources with centre and surrounds at
// -3 dB and no LFE. `mask` has the WAVE speaker bits (foobar2000's channel
// configuration is the same); one that doesn't fit the count is ignored.
struct StereoMix {
    std::vector<float> left, right;
};
StereoMix stereoMixFor(uint32_t channels, uint32_t mask);

// Similarity of 512 slices of the track, 0.5 unrelated, 1 the same. Not
// stored in the cache: the same tables give the same result.
std::vector<float> selfSimilarity(const std::vector<float>& spec, const std::vector<float>& chroma);

class TrackFeatureAnalyzer {
public:
    // `expectedFrames`, the declared length, lays out the columns; the decoded
    // length may differ. Without one (0) there are no features.
    TrackFeatureAnalyzer(uint32_t sampleRate, uint64_t expectedFrames);
    ~TrackFeatureAnalyzer();
    TrackFeatureAnalyzer(const TrackFeatureAnalyzer&) = delete;
    TrackFeatureAnalyzer& operator=(const TrackFeatureAnalyzer&) = delete;

    // Segment mode, as TrackAnalyzer: setPosition() names the frame of the next
    // sample. Frames in [start, end) count; the spectra near the edges also need
    // the marginFrames() before and after.
    void setRange(uint64_t start, uint64_t end);
    void setPosition(uint64_t frame);
    static uint64_t marginFrames(uint32_t sampleRate);

    // Interleaved audio of `channels` channels; samples that aren't finite count as 0
    void process(const float* samples, size_t frames, uint32_t channels, uint32_t mask = 0);
    void process(const double* samples, size_t frames, uint32_t channels, uint32_t mask = 0);

    // Finishes the segment. A range the audio didn't fill ends where it did.
    FeaturePart takePart();

    // The whole track from its parts in track order. None below
    // kMinTrackSeconds, or when the parts don't join.
    static std::optional<TrackFeatures> finish(std::vector<FeaturePart> parts);

private:
    struct Impl;
    std::unique_ptr<Impl> _impl;
};

JL_COMPONENT_END
