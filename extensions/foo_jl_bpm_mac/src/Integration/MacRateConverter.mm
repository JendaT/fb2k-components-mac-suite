//
//  MacRateConverter.mm
//  foo_jl_bpm_mac
//

#import <AVFoundation/AVFoundation.h>

#include "MacRateConverter.h"

#include "bpm/LogMelSpectrogram.h"

#include <cmath>
#include <cstring>

JL_COMPONENT_BEGIN(bpm)

namespace {

class MacRateConverter final : public RateConverter {
public:
    MacRateConverter(double inputRate, AVAudioConverter *converter)
        : inputRate_(inputRate), converter_(converter) {}

    bool process(const float *samples, size_t count, std::vector<float> &out) override {
        @autoreleasepool {
            AVAudioPCMBuffer *input = [[AVAudioPCMBuffer alloc] initWithPCMFormat:converter_.inputFormat
                                                                    frameCapacity:static_cast<AVAudioFrameCount>(count)];
            if (!input) return false;
            std::memcpy(input.floatChannelData[0], samples, count * sizeof(float));
            input.frameLength = static_cast<AVAudioFrameCount>(count);
            return convert(input, false, out);
        }
    }

    bool finish(std::vector<float> &out) override {
        @autoreleasepool {
            return convert(nil, true, out);
        }
    }

private:
    // Runs the converter until it wants more input (or, at the end, has
    // given everything), appending its output
    bool convert(AVAudioPCMBuffer *input, bool end, std::vector<float> &out) {
        __block bool supplied = input == nil;
        AVAudioConverterInputBlock feed = ^AVAudioBuffer *(AVAudioPacketCount packets, AVAudioConverterInputStatus *status) {
            (void)packets;
            if (!supplied) {
                supplied = true;
                *status = AVAudioConverterInputStatus_HaveData;
                return input;
            }
            *status = end ? AVAudioConverterInputStatus_EndOfStream : AVAudioConverterInputStatus_NoDataNow;
            return nil;
        };
        const AVAudioFrameCount capacity = static_cast<AVAudioFrameCount>(
            std::ceil((input ? input.frameLength : 0) * kMelSampleRate / inputRate_) + 4096);
        for (;;) {
            AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:converter_.outputFormat frameCapacity:capacity];
            NSError *error = nil;
            const AVAudioConverterOutputStatus status = [converter_ convertToBuffer:buffer error:&error withInputFromBlock:feed];
            if (status == AVAudioConverterOutputStatus_Error) return false;
            const float *samples = buffer.floatChannelData[0];
            out.insert(out.end(), samples, samples + buffer.frameLength);
            if (status == AVAudioConverterOutputStatus_InputRanDry || status == AVAudioConverterOutputStatus_EndOfStream) return true;
            if (buffer.frameLength == 0) return true;
        }
    }

    const double inputRate_;
    AVAudioConverter *const converter_;
};

} // namespace

std::unique_ptr<RateConverter> makeMacRateConverter(double inputRate) {
    AVAudioFormat *input = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                            sampleRate:inputRate
                                                              channels:1
                                                           interleaved:NO];
    AVAudioFormat *output = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                             sampleRate:kMelSampleRate
                                                               channels:1
                                                            interleaved:NO];
    AVAudioConverter *converter = input && output ? [[AVAudioConverter alloc] initFromFormat:input toFormat:output] : nil;
    if (!converter) return nullptr;
    // High, not max: as close to soxr through the roll-off (0.2% of the
    // network's sure beats differ, against 0.4% at max) and twice as fast
    converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering;
    converter.sampleRateConverterQuality = AVAudioQualityHigh;
    return std::make_unique<MacRateConverter>(inputRate, converter);
}

JL_COMPONENT_END
