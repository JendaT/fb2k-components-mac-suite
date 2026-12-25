//
//  MonoResampler.cpp
//  core/bpm
//

#include "bpm/MonoResampler.h"

#include "bpm/LogMelSpectrogram.h"

JL_COMPONENT_BEGIN(bpm)

MonoResampler::MonoResampler(double inputRate, const MakeRateConverter &makeConverter) {
    if (!(inputRate > 0.0)) {
        failed_ = true;
    } else if (inputRate == kMelSampleRate) {
        passThrough_ = true;
    } else if (inputRate == 2 * kMelSampleRate || inputRate == 4 * kMelSampleRate) {
        lowpass_.emplace(static_cast<int>(inputRate / kMelSampleRate));
    } else {
        lowpass_.emplace(1);
        if (makeConverter) converter_ = makeConverter(inputRate);
        failed_ = !converter_;
    }
}

void MonoResampler::process(const float *samples, size_t count, std::vector<float> &out) {
    if (failed_ || count == 0) return;
    if (passThrough_) {
        out.insert(out.end(), samples, samples + count);
        return;
    }
    if (!converter_) {
        lowpass_->process(samples, count, out);
        return;
    }
    converted_.clear();
    failed_ = !converter_->process(samples, count, converted_);
    lowpass_->process(converted_.data(), converted_.size(), out);
}

void MonoResampler::finish(std::vector<float> &out) {
    if (failed_ || passThrough_) return;
    if (converter_) {
        converted_.clear();
        failed_ = !converter_->finish(converted_);
        lowpass_->process(converted_.data(), converted_.size(), out);
    }
    lowpass_->finish(out);
}

JL_COMPONENT_END
