#pragma once
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <exception>
#include <fstream>
#include <limits>
#include <map>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
#include "common/Codec.h"

// What each effect is fed, and how its output is written down. tools/record_reference.mm runs these cases through the
// effects as the host sees them and writes fixtures/effects.txt; the tests run them through the core classes.

JL_COMPONENT_BEGIN(effects_dsp)
namespace cases {

struct Step {
    enum Kind { Run, Flush, EndOfPlayback } kind = Run;
    unsigned rate = 44100, channels = 2;
    std::size_t frames = 0;
    std::vector<std::size_t> chunks = {1024};   // sizes in frames, used in turn
};

struct Case {
    std::string effect, name;
    Bytes preset;
    std::vector<Step> steps;
    std::string stops;                          // the assert that ends the process, if one does
};

template <class... T> Bytes preset(T... fields) {
    Bytes out;
    auto add = [&out](auto v) {
        static_assert(sizeof v == 4);
        const auto bits = std::bit_cast<std::uint32_t>(v);
        for (int i = 0; i < 4; ++i) out.push_back(static_cast<std::uint8_t>(bits >> (8 * i)));
    };
    (add(fields), ...);
    return out;
}

inline Step run(unsigned rate, unsigned channels, std::size_t frames, std::vector<std::size_t> chunks = {1024}) {
    return {Step::Run, rate, channels, frames, std::move(chunks)};
}
inline Step flush() { return {Step::Flush, 0, 0, 0, {}}; }
inline Step endOfPlayback() { return {Step::EndOfPlayback, 0, 0, 0, {}}; }

inline std::vector<Case> all() {
    const float nan = std::numeric_limits<float>::quiet_NaN();
    const std::vector<std::size_t> uneven = {1, 7, 480, 1023, 64};
    std::vector<Case> c = {
        {"echo", "default", {}, {run(44100, 2, 12000)}, {}},
        {"echo", "uneven-chunks", preset(10.0f, 0.9f, 0.7f), {run(48000, 1, 3000, uneven)}, {}},
        {"echo", "no-delay", preset(0.0f, 0.5f, 0.5f), {run(44100, 2, 100)}, {}},
        {"echo", "longest", preset(5000.0f, 1.0f, 1.0f), {run(1000, 2, 7000)}, {}},
        {"echo", "too-long", preset(5001.0f, 0.5f, 0.5f), {run(1000, 2, 6000)}, {}},
        {"echo", "formats", preset(2.0f, 0.5f, 0.4f),
            {run(44100, 2, 500), run(44100, 1, 500), run(96000, 6, 500), run(44100, 6, 500)}, {}},
        // The second half of the buffer still has its old audio after the flush.
        {"echo", "flush", preset(2000.0f, 0.5f, 0.5f), {run(1000, 1, 5000), flush(), run(1000, 1, 3000)}, {}},

        {"tremolo", "default", {}, {run(44100, 2, 10000)}, {}},
        {"tremolo", "full-depth", preset(20.0f, 1.0f), {run(192000, 6, 12000, uneven)}, {}},
        {"tremolo", "formats-flush", preset(12.5f, 0.8f),
            {run(44100, 1, 3000), run(8000, 2, 700), flush(), run(8000, 2, 700)}, {}},

        {"iir_filter", "default", {}, {run(44100, 2, 2000)}, {}},
        {"iir_filter", "formats-flush", preset(std::int32_t{0}, 300.0f, 4.0f, 0.0f),
            {run(48000, 2, 700, uneven), run(48000, 1, 300), run(96000, 1, 700), flush(), run(96000, 1, 300)}, {}},
        // Above half the sample rate the poles leave the unit circle: the output grows.
        {"iir_filter", "unstable", preset(std::int32_t{0}, 20000.0f, 0.707f, 0.0f), {run(32000, 2, 60)}, {}},

        {"wahwah", "default", {}, {run(44100, 2, 6000)}, {}},
        {"wahwah", "lowest", preset(8.0f, 1.0f, 0.5f, 200.0f, 3000.0f), {run(48000, 1, 7000, uneven)}, {}},
        {"wahwah", "highest", preset(10.0f, 1.0f, 10.0f, 19000.0f, 3000.0f), {run(96000, 2, 11000)}, {}},
        {"wahwah", "formats-flush", preset(3.0f, 0.6f, 4.0f, 900.0f, 400.0f),
            {run(44100, 2, 900), run(44100, 6, 500), run(88200, 6, 500), flush(), run(88200, 6, 300)}, {}},
        {"wahwah", "nan-range", preset(1.5f, 0.7f, 2.5f, 700.0f, nan), {run(44100, 1, 300)}, {}},

        // With feedback the output grows without limit and is NaN after some 50 frames, by default too.
        {"phaser", "default", {}, {run(44100, 2, 48, {20})}, {}},
        {"phaser", "default-to-nan", {}, {run(44100, 2, 6000)}, {}},
        {"phaser", "no-feedback", preset(0.5f, 0.7f, 0.0f, std::int32_t{6}, 0.5f), {run(44100, 2, 6000)}, {}},
        {"phaser", "one-stage", preset(5.0f, 1.0f, 0.0f, std::int32_t{1}, 1.0f), {run(48000, 1, 10000, uneven)}, {}},
        {"phaser", "strongest", preset(5.0f, 1.0f, 0.99f, std::int32_t{12}, 1.0f), {run(48000, 1, 4000, uneven)}, {}},
        {"phaser", "too-many-stages", preset(0.5f, 0.7f, 0.0f, std::int32_t{20}, 0.5f), {run(44100, 2, 1500)}, {}},
        {"phaser", "no-stages", preset(0.5f, 0.7f, 0.5f, std::int32_t{0}, 0.5f), {run(44100, 2, 300)}, {}},
        {"phaser", "negative-stages", preset(0.5f, 0.7f, 0.5f, std::int32_t{-3}, 0.5f), {run(44100, 2, 300)}, {}},
        {"phaser", "formats-flush", preset(2.0f, 0.5f, 0.0f, std::int32_t{4}, 0.4f),
            {run(44100, 10, 700), run(96000, 2, 700), flush(), run(96000, 2, 400)}, {}},

        {"chorus", "default", {}, {run(44100, 2, 6000)}, {}},
        {"chorus", "longest", preset(50.0f, 5.0f, 1.0f, 0.95f, 1.0f), {run(192000, 1, 50000, uneven)}, {}},
        {"chorus", "formats-flush", preset(3.0f, 2.0f, 0.5f, 0.6f, 0.5f),
            {run(44100, 10, 700), run(44100, 2, 700), run(96000, 2, 900), flush(), run(96000, 2, 700)}, {}},
        {"chorus", "nan-depth", preset(20.0f, 0.5f, nan, 0.3f, 0.5f), {run(44100, 2, 300)}, {}},

        {"vibrato", "default", {}, {run(44100, 2, 6000)}, {}},
        {"vibrato", "highest-rate", preset(14.0f, 1.0f), {run(384000, 1, 40000, uneven)}, {}},
        {"vibrato", "formats-flush", preset(9.0f, 0.9f),
            {run(44100, 10, 900), run(44100, 2, 900), run(96000, 2, 1200), flush(), run(96000, 2, 900)}, {}},
        {"vibrato", "nan-depth", preset(5.0f, nan), {run(44100, 2, 300)}, {}},

        {"reverb", "default", {}, {run(44100, 2, 8000)}, {}},
        {"reverb", "mono", preset(0.8f, 0.2f, 0.6f, 0.4f, 0.5f), {run(48000, 1, 6000, uneven)}, {}},
        {"reverb", "largest", preset(1.0f, 0.0f, 1.0f, 0.0f, 0.0f), {run(44100, 2, 8000)}, {}},
        {"reverb", "formats-flush", preset(0.6f, 0.5f, 0.5f, 0.5f, 1.0f),
            {run(44100, 6, 3000), run(96000, 1, 2500), flush(), run(96000, 2, 2500)}, {}},
    };
    for (std::int32_t type = -1; type <= 12; ++type) {
        c.push_back({"iir_filter", "type" + std::to_string(type), preset(type, 2500.0f, 2.0f, 6.0f), {run(44100, 2, 800)}, {}});
    }

    struct Stretch { const char* effect; std::vector<float> amounts; };
    for (const Stretch& s : {Stretch{"pitch_shift", {-12, 3.5f, 12}}, Stretch{"tempo_shift", {-50, 12.5f, 100}},
                             Stretch{"rate_shift", {-50, 12.5f, 100}}}) {
        const std::string e = s.effect;
        const float middle = s.amounts[1];
        c.push_back({e, "default", {}, {run(44100, 2, 3000)}, {}});
        for (const float amount : s.amounts) {
            c.push_back({e, "amount" + std::to_string(static_cast<int>(amount)), preset(amount), {run(44100, 2, 24000)}, {}});
        }
        c.push_back({e, "uneven-chunks", preset(middle), {run(48000, 1, 24000, {64, 7, 480, 1, 1023, 4096})}, {}});
        c.push_back({e, "mono-1-frame", preset(s.amounts[2]), {run(8000, 1, 3000, {1})}, {}});
        c.push_back({e, "large-chunk", preset(s.amounts[0]), {run(44100, 2, 40000, {40000})}, {}});
        c.push_back({e, "flush", preset(middle), {run(44100, 2, 10000), flush(), run(44100, 2, 10000)}, {}});
        c.push_back({e, "end-of-playback", preset(middle),
            {run(44100, 2, 10000), endOfPlayback(), run(44100, 2, 10000), endOfPlayback(), flush(), run(44100, 2, 9000)}, {}});
        // Nothing is cleared: what is left of one format comes out in the next. Only towards fewer channels, since the
        // other way the library reads past its buffer (StretchProcessorTests), with a different result each time.
        c.push_back({e, "formats", preset(middle),
            {run(44100, 6, 9000), run(96000, 6, 16000), run(96000, 2, 16000), run(48000, 1, 9000)}, {}});
        c.push_back({e, "192-khz", preset(middle), {run(192000, 2, 50000, {4096})}, {}});
        c.push_back({e, "15-channels", preset(middle), {run(44100, 15, 9000)}, {}});
        // The new format is remembered before the library refuses it, so only the first chunk throws at 0.
        c.push_back({e, "above-192-khz-at-0", preset(0.0f), {run(200000, 2, 3000)}, {}});
        c.push_back({e, "above-192-khz", preset(middle), {run(200000, 2, 3000)}, {}});
        c.push_back({e, "above-192-khz-later", preset(middle), {run(44100, 2, 9000), run(352800, 2, 9000)}, {}});
        c.push_back({e, "17-channels-at-0", preset(0.0f), {run(44100, 17, 3000)}, {}});
        c.push_back({e, "17-channels", preset(middle), {run(44100, 17, 3000)}, {}});
        c.push_back({e, "16-channels-at-0", preset(0.0f), {run(44100, 16, 3000)}, {}});
        c.push_back({e, "16-channels", preset(middle), {run(44100, 16, 9000)}, "numChannels < 16"});
    }
    // The filter holds 33 frames from the start, and exactly 64 is one too few.
    c.push_back({"tempo_shift", "stereo-1-frame", preset(12.5f), {run(44100, 2, 9000, {1})}, "numSamples > ilength"});
    c.push_back({"tempo_shift", "stereo-31-frames", preset(12.5f), {run(44100, 2, 9000, {31})}, "numSamples > ilength"});
    c.push_back({"tempo_shift", "stereo-32-frames", preset(12.5f), {run(44100, 2, 9000, {32})}, {}});
    c.push_back({"rate_shift", "below-minus-100", preset(-150.0f), {run(44100, 2, 9000)}, "cutoffFreq >= 0"});
    return c;
}

// The same numbers on every platform: integers and exact divisions only.
class Signal {
public:
    double next(std::size_t frame, unsigned channel) {
        state_ ^= state_ << 13;
        state_ ^= state_ >> 7;
        state_ ^= state_ << 17;
        const double noise = static_cast<double>(static_cast<std::int32_t>(state_ >> 32)) / 4294967296.0;   // -0.5 to 0.5
        const int period = 97 + 13 * static_cast<int>(channel % 8);
        const int phase = static_cast<int>(frame % static_cast<std::size_t>(period));
        const double triangle = static_cast<double>(std::abs(2 * phase - period)) / period - 0.5;
        const double half = 0.5 * noise;
        return half + triangle;
    }
private:
    std::uint64_t state_ = 0x9E3779B97F4A7C15ull;
};

// An effect behind the host's interface or a core class.
struct Effect {
    virtual ~Effect() = default;
    // Interleaved audio, changed in place. False: the chunk is taken out of the stream.
    virtual bool chunk(std::vector<double>& data, unsigned channels, unsigned rate) = 0;
    virtual void flush() = 0;
    virtual void endOfPlayback() = 0;
    virtual double latency() = 0;
};

struct Recording {
    std::string chunks;                         // frames that came out of each: "1024*3 512", "-" for none, or what was thrown
    std::uint64_t hash = 0;                     // of all output, bit by bit
    std::vector<double> samples;                // the latency after each step, then values spread over the output
};

inline constexpr std::size_t kSamples = 48;

inline Recording record(const Case& c, Effect& effect) {
    std::vector<std::string> events;
    std::vector<double> output;
    Recording r;
    Signal signal;
    std::size_t frame = 0;
    for (const Step& step : c.steps) {
        if (step.kind == Step::Flush) effect.flush();
        if (step.kind == Step::EndOfPlayback) effect.endOfPlayback();
        for (std::size_t done = 0, n = 0; done < step.frames; ++n) {
            const std::size_t frames = std::min(step.chunks[n % step.chunks.size()], step.frames - done);
            std::vector<double> data;
            data.reserve(frames * step.channels);
            for (std::size_t i = 0; i < frames; ++i, ++frame) {
                for (unsigned ch = 0; ch < step.channels; ++ch) data.push_back(signal.next(frame, ch));
            }
            done += frames;
            try {
                if (effect.chunk(data, step.channels, step.rate)) {
                    events.push_back(std::to_string(data.size() / step.channels));
                    output.insert(output.end(), data.begin(), data.end());
                } else {
                    events.push_back("-");
                }
            } catch (const std::exception& e) {
                events.push_back("[" + std::string(e.what()) + "]");
            }
        }
        r.samples.push_back(effect.latency());
    }

    for (std::size_t i = 0; i < events.size();) {
        std::size_t same = i;
        while (same < events.size() && events[same] == events[i]) ++same;
        if (i) r.chunks += ' ';
        r.chunks += events[i];
        if (same - i > 1) r.chunks += "*" + std::to_string(same - i);
        i = same;
    }
    Fnv1a64 hash;
    for (const double v : r.samples) hash.add(std::bit_cast<std::uint64_t>(v));
    for (const double v : output) hash.add(std::bit_cast<std::uint64_t>(v));
    r.hash = hash.state;
    const std::size_t count = std::min(kSamples, output.size());
    for (std::size_t i = 0; i < count; ++i) r.samples.push_back(output[count == 1 ? 0 : i * (output.size() - 1) / (count - 1)]);
    return r;
}

inline std::string hex(std::uint64_t v) {
    char text[17];
    std::snprintf(text, sizeof text, "%016llx", static_cast<unsigned long long>(v));
    return text;
}

// Four lines a case: "effect name", the chunks, the hash, the samples as the bits of doubles.
inline std::string written(const Case& c, const Recording& r) {
    std::string out = c.effect + " " + c.name + "\n" + r.chunks + "\n" + hex(r.hash) + "\n";
    for (std::size_t i = 0; i < r.samples.size(); ++i) out += (i ? " " : "") + hex(std::bit_cast<std::uint64_t>(r.samples[i]));
    return out + "\n";
}

inline std::map<std::string, Recording> readRecordings(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    std::map<std::string, Recording> out;
    std::string name, hash, samples;
    Recording r;
    while (std::getline(file, name) && std::getline(file, r.chunks) && std::getline(file, hash) && std::getline(file, samples)) {
        r.hash = std::stoull(hash, nullptr, 16);
        r.samples.clear();
        for (std::size_t i = 0; i + 16 <= samples.size(); i += 17) {
            r.samples.push_back(std::bit_cast<double>(static_cast<std::uint64_t>(std::stoull(samples.substr(i, 16), nullptr, 16))));
        }
        if (!out.emplace(name, r).second) throw std::runtime_error("recorded twice: " + name);
    }
    return out;
}

// Whether a * b + c is rounded once here, as it was where the reference was recorded. If not, the last bits differ.
inline bool fusesMultiplyAdd() {
    volatile double a = 1 + 0x1p-30, c = -(1 + 0x1p-29);
    const double x = a, y = c;
    return x * x + y != 0;
}

// SoundTouch has its own code for x64, which returns stereo in even numbers of frames, so x64 has its own reference.
inline const char* referenceName() { return fusesMultiplyAdd() ? "effects.txt" : "effects-x64.txt"; }

// Whether the case ends the process here: the x64 code doesn't check this one.
inline bool stops(const Case& c) {
    return !c.stops.empty() && (fusesMultiplyAdd() || c.stops != "numSamples > ilength");
}

} // namespace cases
JL_COMPONENT_END
