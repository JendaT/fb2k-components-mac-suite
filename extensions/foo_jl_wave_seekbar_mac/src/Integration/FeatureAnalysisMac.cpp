//
//  FeatureAnalysisMac.cpp
//  foo_wave_seekbar_mac
//
//  The analysis for the GPU designs, for core's scanner and cache.
//

#include "../fb2k_sdk.h"
#include "../Core/TrackFeatureAnalyzer.h"
#include "../Core/TrackFeatureCodec.h"
#include "wave_seekbar/fb2k/FeatureAnalysis.h"

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

using namespace waveseek::gpu;

struct Segment final : FeatureSegment {
    Segment(uint32_t sampleRate, uint64_t expectedFrames) { analyzer.emplace(sampleRate, expectedFrames); }
    void setRange(uint64_t start, uint64_t end) override { analyzer->setRange(start, end); }
    void setPosition(uint64_t frame) override { analyzer->setPosition(frame); }
    void process(const audio_sample* samples, size_t frames, uint32_t channels, uint32_t config) override {
        analyzer->process(samples, frames, channels, config);
    }
    // Its tables go now: the segments wait for each other until join
    void finish() override {
        part = analyzer->takePart();
        analyzer.reset();
    }

    std::optional<TrackFeatureAnalyzer> analyzer;
    FeaturePart part;
};

struct Analysis final : FeatureAnalysis {
    uint64_t marginFrames(uint32_t sampleRate) const override { return TrackFeatureAnalyzer::marginFrames(sampleRate); }
    std::unique_ptr<FeatureSegment> segment(uint32_t sampleRate, uint64_t expectedFrames) const override {
        return std::make_unique<Segment>(sampleRate, expectedFrames);
    }
    FeaturesPtr join(std::vector<std::unique_ptr<FeatureSegment>> segments) const override {
        std::vector<FeaturePart> parts;
        for (const auto& s : segments) {
            if (s) parts.push_back(std::move(static_cast<Segment&>(*s).part));
            else parts.emplace_back();
        }
        return shared(TrackFeatureAnalyzer::finish(std::move(parts)));
    }
    Summary summary(const TrackFeatures& features) const override {
        return { .bpm = features.bpm, .sections = static_cast<size_t>(features.segmentCount) };
    }
    Bytes pack(const TrackFeatures& features) const override { return encodeFeatures(features); }
    FeaturesPtr unpack(ByteView packed) const override { return shared(decodeFeatures(packed.data(), packed.size())); }
    static FeaturesPtr shared(std::optional<TrackFeatures> features) {
        return features ? std::make_shared<const TrackFeatures>(std::move(*features)) : nullptr;
    }
};

// While the component is loaded, so before anything asks for a scan. Never
// destroyed: a scan may outlive the statics.
[[maybe_unused]] const bool known = (setFeatureAnalysis(new Analysis), true);

}  // namespace

JL_COMPONENT_END
