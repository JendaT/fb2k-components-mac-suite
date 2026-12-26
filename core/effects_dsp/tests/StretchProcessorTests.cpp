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

// Why StretchProcessor empties the library when the channels change: its buffer counts its read position in frames and keeps the number when the channels change.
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

// After a refused rate the library has the new channels all the same.
TEST(refusedRateTakesTheChannels) {
    StretchProcessor stretch(Stretch::Rate);
    const std::vector<double> data(9000 * 6, 1.0);
    stretch.process(data.data(), 9000, 2, 44100, 10);
    bool threw = false;
    try { stretch.process(data.data(), 9000, 6, 352800, 10); } catch (const std::runtime_error&) { threw = true; }
    CHECK(threw);
    CHECK(stretch.process(data.data(), 9000, 6, 352800, 10) == Result::Replaced);
    CHECK_NEAR(stretch.output().back(), 1.0f, 0.01f);
}

// With another number of channels the effect starts afresh, as after a seek. (A new one differs by some 20 frames: the
// library fills in the silence before the start for stereo, before it hears of the channels.)
TEST(otherChannelsStartAfresh) {
    std::vector<double> data(9000 * 6);
    for (std::size_t i = 0; i < data.size(); ++i) data[i] = 0.4 * std::sin(0.013 * static_cast<double>(i));
    struct Kind { Stretch kind; float amount; };
    for (const Kind k : {Kind{Stretch::Pitch, 3.5f}, Kind{Stretch::Tempo, 12.5f}, Kind{Stretch::Rate, 12.5f}}) {
        for (const auto& [before, after] : {std::pair{1u, 2u}, std::pair{1u, 6u}, std::pair{2u, 6u}, std::pair{6u, 2u}}) {
            StretchProcessor used(k.kind), fresh(k.kind);
            for (int i = 0; i < 3; ++i) used.process(data.data(), 7000, before, 44100, k.amount);
            fresh.process(data.data(), 7000, after, 44100, k.amount);
            fresh.reset();
            for (int i = 0; i < 4; ++i) {
                const Result a = used.process(data.data(), 9000, after, 44100, k.amount);
                const Result b = fresh.process(data.data(), 9000, after, 44100, k.amount);
                CHECK(a == b);
                if (a != Result::Replaced || b != Result::Replaced) continue;
                CHECK_EQ(used.output().size(), fresh.output().size());
                CHECK(std::ranges::equal(used.output(), fresh.output()));
            }
        }
    }
}
