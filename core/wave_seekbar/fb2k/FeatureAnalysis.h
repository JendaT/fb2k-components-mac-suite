//
//  FeatureAnalysis.h
//  foo_wave_seekbar_mac
//
//  What the GPU designs need to know about a track, gathered while the
//  scanner decodes it. The analysis and the features' layout are the
//  platform's: here they are only passed on.
//

#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"
#include "wave_seekbar/DesignPanel.h"
#include <memory>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// One segment's audio, from its own decoder
class FeatureSegment {
public:
    virtual ~FeatureSegment() = default;
    // Frames in [start, end) count; the edges also need the marginFrames()
    // before and after. setPosition() names the frame of the next sample.
    virtual void setRange(uint64_t start, uint64_t end) = 0;
    virtual void setPosition(uint64_t frame) = 0;
    // Interleaved; `config` is audio_chunk's channel configuration
    virtual void process(const audio_sample* samples, size_t frames, uint32_t channels, uint32_t config) = 0;
    // No more audio follows
    virtual void finish() = 0;
};

// Called from any thread
class FeatureAnalysis {
public:
    struct Summary {
        double bpm = 0;
        size_t sections = 0;
    };

    virtual ~FeatureAnalysis() = default;

    virtual uint64_t marginFrames(uint32_t sampleRate) const = 0;
    // `expectedFrames` is the declared length, 0 when it is unknown
    virtual std::unique_ptr<FeatureSegment> segment(uint32_t sampleRate, uint64_t expectedFrames) const = 0;
    // The whole track from its finished segments in track order; null when
    // they give none
    virtual FeaturesPtr join(std::vector<std::unique_ptr<FeatureSegment>> segments) const = 0;
    virtual Summary summary(const waveseek::gpu::TrackFeatures& features) const = 0;

    // As the cache stores them; empty and null for what can't be used
    virtual Bytes pack(const waveseek::gpu::TrackFeatures& features) const = 0;
    virtual FeaturesPtr unpack(ByteView packed) const = 0;
};

// The platform's, set before the service starts and never destroyed. Null
// without one: no track has features then.
const FeatureAnalysis* featureAnalysis();
void setFeatureAnalysis(const FeatureAnalysis* analysis);

JL_COMPONENT_END
