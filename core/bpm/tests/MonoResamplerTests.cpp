//
//  MonoResamplerTests.cpp
//  core/bpm
//
//  Which way the samples go to the beat network's rate, and what happens
//  when the platform's converter fails.
//

#include "bpm/LogMelSpectrogram.h"
#include "bpm/MonoResampler.h"
#include "common/tests/Check.h"

#include <cmath>
#include <limits>

using namespace jl::bpm;

namespace {

std::vector<float> tone(size_t count) {
    std::vector<float> out(count);
    for (size_t i = 0; i < count; i++) out[i] = static_cast<float>(std::sin(0.05 * static_cast<double>(i)));
    return out;
}

struct Calls { int made = 0, processed = 0, finished = 0; double rate = 0; };

// Gives its input back and two more samples at the end. Fails at the nth call
struct Echo final : RateConverter {
    Calls &calls;
    int failAt;
    Echo(Calls &c, int f) : calls(c), failAt(f) {}
    bool process(const float *samples, size_t count, std::vector<float> &out) override {
        calls.processed++;
        out.insert(out.end(), samples, samples + count);
        return calls.processed != failAt;
    }
    bool finish(std::vector<float> &out) override {
        calls.finished++;
        out.insert(out.end(), { 0.5f, 0.25f });
        return failAt != 0;
    }
};

MakeRateConverter echo(Calls &calls, int failAt = -1) {
    return [&calls, failAt](double rate) {
        calls.made++;
        calls.rate = rate;
        return std::make_unique<Echo>(calls, failAt);
    };
}

std::vector<float> through(MonoResampler &r, const std::vector<float> &in, size_t block) {
    std::vector<float> out;
    for (size_t at = 0; at < in.size(); at += block) r.process(in.data() + at, std::min(block, in.size() - at), out);
    r.finish(out);
    return out;
}

std::vector<float> lowpassed(const std::vector<float> &in, int factor) {
    ResampleLowpass lowpass(factor);
    std::vector<float> out;
    lowpass.process(in.data(), in.size(), out);
    lowpass.finish(out);
    return out;
}

TEST(sameRatePassesThrough) {
    Calls calls;
    MonoResampler r(kMelSampleRate, echo(calls));
    const std::vector<float> in = tone(3000);
    CHECK(through(r, in, 700) == in);
    CHECK(r.ok());
    CHECK_EQ(calls.made, 0);
}

TEST(twiceAndFourTimesAreDivided) {
    for (int factor : { 2, 4 }) {
        Calls calls;
        MonoResampler r(factor * kMelSampleRate, echo(calls));
        const std::vector<float> in = tone(9001);
        CHECK(through(r, in, 700) == lowpassed(in, factor));
        CHECK(r.ok());
        CHECK_EQ(calls.made, 0);
    }
}

TEST(otherRatesAreConverted) {
    for (double rate : { 8000.0, 11025.0, 48000.0, 96000.0, 176400.0 }) {
        Calls calls;
        MonoResampler r(rate, echo(calls));
        std::vector<float> in = tone(3000);
        const std::vector<float> out = through(r, in, 1000);
        CHECK_EQ(calls.rate, rate);
        CHECK_EQ(calls.made, 1);
        CHECK_EQ(calls.processed, 3);
        CHECK_EQ(calls.finished, 1);
        in.insert(in.end(), { 0.5f, 0.25f });
        CHECK(out == lowpassed(in, 1));
    }
}

TEST(noConverter) {
    const std::vector<float> in = tone(100);
    MonoResampler none(48000, {});
    MonoResampler null(48000, [](double) { return std::unique_ptr<RateConverter>(); });
    for (MonoResampler *r : { &none, &null }) {
        CHECK(!r->ok());
        CHECK(through(*r, in, 50).empty());
    }
}

TEST(unusableRates) {
    Calls calls;
    for (double rate : { 0.0, -44100.0, std::numeric_limits<double>::quiet_NaN() }) CHECK(!MonoResampler(rate, echo(calls)).ok());
    CHECK_EQ(calls.made, 0);
}

TEST(failureStays) {
    Calls calls;
    MonoResampler r(48000, echo(calls, 2));
    const std::vector<float> in = tone(100);
    std::vector<float> out;
    r.process(in.data(), in.size(), out);
    CHECK(r.ok());
    r.process(in.data(), in.size(), out);
    CHECK(!r.ok());
    const size_t before = out.size();
    r.process(in.data(), in.size(), out);
    r.finish(out);
    CHECK_EQ(out.size(), before);
    CHECK_EQ(calls.processed, 2);
    CHECK_EQ(calls.finished, 0);

    MonoResampler atEnd(48000, echo(calls, 0));
    atEnd.finish(out);
    CHECK(!atEnd.ok());
}

TEST(emptyInputIsSkipped) {
    Calls calls;
    MonoResampler r(48000, echo(calls));
    std::vector<float> out;
    r.process(nullptr, 0, out);
    CHECK_EQ(calls.processed, 0);
}

} // namespace
