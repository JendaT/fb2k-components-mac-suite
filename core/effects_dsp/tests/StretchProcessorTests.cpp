#include <algorithm>
#include <cmath>
#include "SoundTouch/FIFOSampleBuffer.h"
#include "common/tests/Check.h"
#include "effects_dsp/StretchProcessor.h"

using namespace jl::effects_dsp;
using Result = StretchProcessor::Result;

namespace {

// Frames that come out of a second of mono silence at 44.1 kHz.
std::size_t framesOut(Stretch kind, float amount, std::size_t chunk) {
    StretchProcessor stretch(kind);
    const std::vector<double> data(chunk, 0.0);
    std::size_t out = 0;
    for (std::size_t done = 0; done + chunk <= 44100; done += chunk) {
        if (stretch.process(data.data(), chunk, 1, 44100, amount) == Result::Replaced) out += stretch.output().size();
    }
    return out;
}

} // namespace

TEST(length) {
    for (const std::size_t chunk : {std::size_t{1}, std::size_t{100}, std::size_t{4410}}) {
        // Up to a tenth of a second is still in the library at the end.
        CHECK_NEAR(static_cast<double>(framesOut(Stretch::Pitch, 5, chunk)), 44100 - 2205, 2205);
        CHECK_NEAR(static_cast<double>(framesOut(Stretch::Tempo, 100, chunk)), 22050 - 2205, 2205);
        CHECK_NEAR(static_cast<double>(framesOut(Stretch::Rate, 100, chunk)), 22050 - 2205, 2205);
    }
}

TEST(amountOfZeroLeavesTheChunk) {
    StretchProcessor stretch(Stretch::Tempo);
    CHECK_EQ(stretch.latency(), 0.0);
    const std::vector<double> data(2048, 0.5);
    CHECK(stretch.process(data.data(), 1024, 2, 44100, 0) == Result::Unchanged);
    CHECK(stretch.latency() > 0);
}

// Today's result: the format is remembered before the library refuses it, so only the first chunk throws.
TEST(refusedFormatsThrowOnce) {
    struct Format { unsigned channels, rate; };
    const std::vector<double> data(17 * 64, 0.0);
    for (const Format f : {Format{2, 192001}, Format{17, 44100}}) {
        StretchProcessor stretch(Stretch::Rate);
        bool threw = false;
        try { stretch.process(data.data(), 64, f.channels, f.rate, 0); } catch (const std::runtime_error&) { threw = true; }
        CHECK(threw);
        CHECK(stretch.process(data.data(), 64, f.channels, f.rate, 0) == Result::Unchanged);
        threw = false;
        try { stretch.process(data.data(), 64, f.channels, f.rate, 10); } catch (const std::runtime_error&) { threw = true; }
        CHECK(threw);
    }
}

// Today's result: the library's buffer counts its read position in frames and keeps the number when the channels change.
// With more channels it then points too far, and past the end of the buffer if there was more to read.
TEST(moreChannelsMoveTheReadPosition) {
    soundtouch::FIFOSampleBuffer buffer(1);
    std::vector<float> samples(100);
    for (std::size_t i = 0; i < samples.size(); ++i) samples[i] = static_cast<float>(i);
    buffer.putSamples(samples.data(), 100);
    buffer.receiveSamples(10u);
    CHECK_EQ(buffer.ptrBegin()[0], 10.0f);
    buffer.setChannels(2);
    CHECK_EQ(buffer.numSamples(), 45u);
    CHECK_EQ(buffer.ptrBegin()[0], 20.0f);                 // 10 would be right
}

// Today's result: the library refuses the rate before it hears of the channels, so it takes stereo for the 6 channels it
// had, and reads three times the input. The larger chunk before keeps that inside the memory of the buffers.
TEST(refusedRateKeepsTheChannels) {
    StretchProcessor stretch(Stretch::Rate);
    stretch.process(std::vector<double>(30000 * 6, 0.0).data(), 30000, 6, 44100, 10);
    std::vector<double> stereo(9000 * 2, 0.0);
    for (std::size_t i = 0; i < 9000; i += 3) stereo[i * 2] = stereo[i * 2 + 1] = 1;   // 1 in the first 2 of 6 channels
    bool threw = false;
    try { stretch.process(stereo.data(), 9000, 2, 352800, 10); } catch (const std::runtime_error&) { threw = true; }
    CHECK(threw);
    CHECK(stretch.process(stereo.data(), 9000, 2, 352800, 10) == Result::Replaced);
    const auto out = stretch.output();
    CHECK(out.size() >= 600);
    for (std::size_t i = 0; i < 600 && out.size() >= 600; ++i) {   // the end of it, in the library's frames of 6
        const std::size_t at = out.size() / 6 * 6 - 600 + i;
        CHECK_NEAR(out[at], i % 6 < 2 ? 1.0f : 0.0f, 0.01f);       // stereo would have a 1 in one frame of three
    }
}
