//
//  TrackFeatureAnalyzerTests.cpp
//  foo_jl_wave_seekbar_mac
//
//  Unit tests for the features the GPU designs read: tempo, bands, chroma,
//  segments, sample rates, channels, odd input, long tracks and the cache blob.
//  Standalone: no SDK, no Xcode.
//
// TEST_DEPS: src/Core/TrackFeatureCodec.cpp
// TEST_LIBS: -framework Accelerate -lz
//

#include "TestSupport.h"
#include "../src/Core/TrackFeatureAnalyzer.h"
#include "../src/Core/TrackFeatureCodec.h"

#include <zlib.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <functional>
#include <limits>
#include <random>
#include <vector>

using namespace waveseek::gpu;

namespace {

const double kPi = 3.14159265358979323846;

// Interleaved audio of `channels` channels from a function of time and channel
std::vector<float> render(uint32_t rate, double seconds, uint32_t channels,
                          const std::function<double(double, uint32_t)>& at) {
    std::vector<float> out((size_t)(rate * seconds) * channels);
    for (size_t i = 0; i < out.size(); ++i) {
        out[i] = (float)at((double)(i / channels) / rate, (uint32_t)(i % channels));
    }
    return out;
}

std::vector<float> sine(uint32_t rate, double seconds, uint32_t channels, double hz, double amplitude = 0.5) {
    return render(rate, seconds, channels,
                  [=](double t, uint32_t) { return amplitude * std::sin(2.0 * kPi * hz * t); });
}

// One part per range between `cuts`, each fed only the audio around it, in uneven chunks
std::optional<TrackFeatures> analyse(const std::vector<float>& pcm, uint32_t rate, uint32_t channels,
                                     uint64_t declared = 0, std::vector<uint64_t> cuts = {}, uint32_t mask = 0) {
    const uint64_t frames = pcm.size() / channels;
    const uint64_t margin = TrackFeatureAnalyzer::marginFrames(rate);
    cuts.insert(cuts.begin(), 0);
    cuts.push_back(UINT64_MAX);
    std::vector<FeaturePart> parts;
    for (size_t i = 0; i + 1 < cuts.size(); ++i) {
        TrackFeatureAnalyzer a(rate, declared ? declared : frames);
        a.setRange(cuts[i], cuts[i + 1]);
        uint64_t pos = cuts[i] > margin ? cuts[i] - margin : 0;
        const uint64_t end = cuts[i + 1] == UINT64_MAX ? frames : std::min(frames, cuts[i + 1] + margin);
        a.setPosition(pos);
        size_t chunk = 1152;
        while (pos < end) {
            const size_t n = (size_t)std::min<uint64_t>(chunk, end - pos);
            a.process(pcm.data() + pos * channels, n, channels, mask);
            pos += n;
            chunk = chunk == 1152 ? 9001 : 1152;
        }
        parts.push_back(a.takePart());
    }
    return TrackFeatureAnalyzer::finish(std::move(parts));
}

bool allFinite(const TrackFeatures& f) {
    for (const auto* table : { &f.track, &f.spec, &f.chroma, &f.ssm, &f.fineFeat, &f.segments }) {
        for (float v : *table) {
            if (!std::isfinite(v)) return false;
        }
    }
    return std::isfinite(f.bpm) && std::isfinite(f.beatOffset);
}

float trackAt(const TrackFeatures& f, size_t row, size_t column, size_t k) {
    return f.track[(row * kTrackColumns + column) * 4 + k];
}

// Row with the highest value in a column
size_t peakRow(const std::vector<float>& table, size_t rows, size_t column) {
    size_t best = 0;
    for (size_t r = 1; r < rows; ++r) {
        if (table[r * kTrackColumns + column] > table[best * kTrackColumns + column]) best = r;
    }
    return best;
}

size_t bandOf(double hz) {
    return (size_t)(std::log(hz / 30.0) / std::log(16000.0 / 30.0) * kSpecBands);
}

double largestDifference(const std::vector<float>& a, const std::vector<float>& b) {
    if (a.size() != b.size()) return INFINITY;
    double most = 0.0;
    for (size_t i = 0; i < a.size(); ++i) most = std::max(most, (double)std::fabs(a[i] - b[i]));
    return most;
}

// Clicks of decaying noise, the first at `offset` seconds
std::vector<float> clicks(uint32_t rate, double seconds, uint32_t channels, double bpm, double offset) {
    std::mt19937 random(7);
    std::uniform_real_distribution<float> noise(-1.0f, 1.0f);
    const double period = 60.0 / bpm;
    return render(rate, seconds, channels, [&](double t, uint32_t) {
        const double since = std::fmod(t - offset + 100.0 * period, period);
        return t < offset ? 0.0 : 0.8 * noise(random) * std::exp(-since * 60.0);
    });
}

void testTempo() {
    struct { uint32_t rate; double bpm, offset; } cases[] = {
        { 44100, 120.0, 0.25 }, { 8000, 100.0, 0.1 }, { 48000, 140.0, 0.3 },
    };
    for (const auto& c : cases) {
        TEST_CASE("tempo " + std::to_string((int)c.bpm));
        const auto f = analyse(clicks(c.rate, 40.0, 2, c.bpm, c.offset), c.rate, 2);
        CHECK(f && f->isValid(), "features");
        if (!f) continue;
        CHECK_NEAR(f->bpm, c.bpm, 0.15, "bpm");
        const double period = 60.0 / c.bpm;
        const double off = std::remainder(f->beatOffset - c.offset, period);
        CHECK_NEAR(off, 0.0, 0.035, "phase");
        CHECK(f->beatOffset >= 0.0 && f->beatOffset < period, "phase within a beat");
        // An onset on the beat, none between
        const size_t beat = (size_t)std::lround((c.offset + 10 * period) * kFineRate);
        const size_t between = (size_t)std::lround((c.offset + 10.5 * period) * kFineRate);
        float on = 0.0f;
        for (size_t i = beat - 2; i <= beat + 1; ++i) on = std::max(on, f->fineFeat[i * 4 + 3]);
        CHECK(on > 0.5f, "onset on the beat");
        CHECK(f->fineFeat[between * 4 + 3] < 0.1f, "no onset between beats");
    }
}

void testSampleRates() {
    // A tone lands in the same band with the same level whatever the rate;
    // at 8 kHz the bands above 4 kHz stay empty
    for (uint32_t rate : { 8000u, 22050u, 44100u, 48000u, 96000u, 192000u }) {
        TEST_CASE("tone at " + std::to_string(rate));
        const auto f = analyse(sine(rate, 2.5, 2, 880.0), rate, 2);
        CHECK(f && f->isValid() && allFinite(*f), "features");
        if (!f) continue;
        CHECK_NEAR(f->duration, 2.5, 1e-3, "duration");
        CHECK_NEAR((double)peakRow(f->spec, kSpecBands, 2048), (double)bandOf(880.0), 2.0, "band");
        CHECK_NEAR(f->spec[peakRow(f->spec, kSpecBands, 2048) * kTrackColumns + 2048], 0.96, 0.04, "level");
        CHECK(peakRow(f->chroma, kChromaBands, 2048) == 0, "A is row 0");
        CHECK_NEAR(trackAt(*f, 0, 2048, 2), 0.3536, 0.06, "rms");
        CHECK_NEAR(trackAt(*f, 1, 2048, 3), 1.0, 1e-3, "correlation");
        CHECK_NEAR(trackAt(*f, 3, 2048, 1), std::log2(880.0 / 30.0) / 9.0, 0.03, "centroid");
        if (rate == 8000) {
            CHECK(f->spec[(kSpecBands - 1) * kTrackColumns + 2048] == 0.0f, "nothing above the spectrum");
        }
    }
    TEST_CASE("C");
    const auto c = analyse(sine(44100, 2.0, 2, 523.25), 44100, 2);
    CHECK(c && peakRow(c->chroma, kChromaBands, 2048) == 3, "C is row 3");
}

void testChannels() {
    TEST_CASE("mono");
    const std::vector<float> mono = clicks(22050, 4.0, 1, 130.0, 0.1);
    std::vector<float> doubled;
    for (float v : mono) doubled.insert(doubled.end(), { v, v });
    const auto one = analyse(mono, 22050, 1), two = analyse(doubled, 22050, 2);
    CHECK(one && two, "features");
    if (one && two) CHECK(one->track == two->track && one->spec == two->spec && one->fineSpec == two->fineSpec, "mono on both");

    TEST_CASE("six channels");
    // Left alone, then the centre alone, then the LFE alone
    const auto wide = analyse(render(22050, 3.0, 6, [](double t, uint32_t c) {
        const uint32_t playing = t < 1.0 ? 0 : t < 2.0 ? 2 : 3;
        return c == playing ? 0.5 * std::sin(2.0 * kPi * 100.0 * t) : 0.0;
    }), 22050, 6, 0, {}, 0x3F);
    CHECK(wide && wide->isValid() && allFinite(*wide), "features");
    if (wide) {
        const size_t left = kTrackColumns / 6, centre = kTrackColumns / 2, lfe = kTrackColumns * 5 / 6;
        auto peak = [&](size_t row, size_t at) {
            float most = 0.0f;
            for (size_t c = at - 40; c < at + 40; ++c) most = std::max(most, trackAt(*wide, row, c, 1));
            return most;
        };
        CHECK_NEAR(peak(0, left), 0.5, 0.01, "left on the left");
        CHECK_NEAR(peak(1, left), 0.0, 1e-6, "and not on the right");
        CHECK_NEAR(peak(0, centre), 0.3536, 0.01, "centre at -3 dB on the left");
        CHECK_NEAR(peak(1, centre), 0.3536, 0.01, "and on the right");
        CHECK_NEAR(peak(0, lfe), 0.0, 1e-6, "no LFE");
    }

    TEST_CASE("stereo mix");
    for (uint32_t channels = 1; channels <= 40; ++channels) {
        for (uint32_t mask : { 0u, 0x63Fu, 0xFFFFFFFFu }) {
            const StereoMix mix = stereoMixFor(channels, mask);
            CHECK(mix.left.size() == channels && mix.right.size() == channels, "a gain per channel");
        }
    }
    const StereoMix side = stereoMixFor(6, 0x60F);
    CHECK(side.left[4] > 0.7f && side.right[4] == 0.0f && side.right[5] > 0.7f, "side channels");
}

void testSegments() {
    TEST_CASE("segments");
    const uint32_t rate = 32000;
    std::mt19937 random(3);
    std::uniform_real_distribution<float> noise(-1.0f, 1.0f);
    std::vector<float> pcm = clicks(rate, 24.0, 2, 125.0, 0.2);
    for (size_t i = 0; i < pcm.size(); ++i) {
        const double t = (double)(i / 2) / rate;
        pcm[i] = pcm[i] * 0.5f + (float)(0.2 * std::sin(2.0 * kPi * (t < 12.0 ? 220.0 : 660.0) * t)) + 0.02f * noise(random);
    }
    const auto whole = analyse(pcm, rate, 2);
    const auto joined = analyse(pcm, rate, 2, 0, { 100001, 100900, 384000, 700003 });
    CHECK(whole && joined, "features");
    if (!whole || !joined) return;
    CHECK(whole->fineSpec == joined->fineSpec, "fine spectrum");
    CHECK(whole->fineFeat == joined->fineFeat, "fine features");
    CHECK(largestDifference(whole->track, joined->track) < 1e-3, "track");
    CHECK(largestDifference(whole->spec, joined->spec) < 1.01 / 255.0, "spectrum");
    CHECK(largestDifference(whole->chroma, joined->chroma) < 1.01 / 255.0, "chroma");
    CHECK(largestDifference(whole->ssm, joined->ssm) < 2e-3, "self-similarity");
    CHECK(largestDifference(whole->segments, joined->segments) < 1e-3, "sections");
    CHECK(whole->bpm == joined->bpm && whole->beatOffset == joined->beatOffset, "tempo");
    CHECK(whole->segmentCount == joined->segmentCount && whole->segmentCount >= 2, "a section change");
    CHECK_NEAR(whole->segments[1], 0.5, 0.02, "where the tone changes");

    TEST_CASE("segments past the end");
    const auto past = analyse(pcm, rate, 2, pcm.size() / 2, { 400000, 900000 });
    CHECK(past && past->fineSpec == whole->fineSpec, "an empty part changes nothing");

    TEST_CASE("gap");
    std::vector<FeaturePart> parts(2);
    for (size_t i = 0; i < 2; ++i) {
        TrackFeatureAnalyzer a(rate, pcm.size() / 2);
        a.setRange(i * 200000, i ? UINT64_MAX : 100000);
        a.setPosition(i * 200000);
        a.process(pcm.data() + i * 400000, 150000, 2);
        parts[i] = a.takePart();
    }
    CHECK(!TrackFeatureAnalyzer::finish(std::move(parts)), "parts that don't join");
}

void testLengths() {
    // Silence, then a tone from the middle on: the step stays in the middle
    // of the decoded audio whatever length was declared
    const uint32_t rate = 16000;
    const std::vector<float> pcm = render(rate, 6.0, 2, [](double t, uint32_t) {
        return t < 3.0 ? 0.0 : 0.5 * std::sin(2.0 * kPi * 300.0 * t);
    });
    for (double factor : { 0.2, 0.999, 1.001, 6.0 }) {
        TEST_CASE("declared " + std::to_string(factor));
        const auto f = analyse(pcm, rate, 2, (uint64_t)(factor * 6.0 * rate));
        CHECK(f && f->isValid() && allFinite(*f), "features");
        if (!f) continue;
        CHECK_NEAR(f->duration, 6.0, 1e-6, "duration");
        size_t step = 0;
        while (step < kTrackColumns && trackAt(*f, 0, step, 2) < 0.05f) ++step;
        CHECK_NEAR((double)step, 2048.0, 8.0, "step");
        CHECK(trackAt(*f, 0, kTrackColumns - 1, 2) > 0.05f, "audio to the end");
        CHECK(f->spec[bandOf(300.0) * kTrackColumns + kTrackColumns - 1] > 0.5f, "spectrum to the end");
    }
    TEST_CASE("no features");
    CHECK(!analyse(sine(44100, 1.0, 2, 440.0), 44100, 2), "one second");
    CHECK(!analyse(pcm, 500, 2), "unusable rate");
    TrackFeatureAnalyzer unknown(rate, 0);
    unknown.process(pcm.data(), pcm.size() / 2, 2);
    std::vector<FeaturePart> parts;
    parts.push_back(unknown.takePart());
    CHECK(!TrackFeatureAnalyzer::finish(std::move(parts)), "unknown length");
    CHECK(!TrackFeatureAnalyzer::finish({}), "no parts");
    const std::vector<float> longer(rate * 2 * 20, 0.1f);
    CHECK(!analyse(longer, rate, 2, 1000), "far past the declared length");
}

void testOddSamples() {
    TEST_CASE("silence");
    const auto silent = analyse(std::vector<float>(22050 * 2 * 3, 0.0f), 22050, 2);
    CHECK(silent && silent->isValid() && allFinite(*silent), "features");
    if (silent) {
        CHECK(silent->segmentCount == 1, "one section");
        CHECK(*std::max_element(silent->fineFeat.begin(), silent->fineFeat.end()) == 0.0f, "no onsets");
        CHECK(trackAt(*silent, 2, 100, 3) == 0.0f, "no loudness");
    }

    TEST_CASE("not finite");
    std::vector<float> pcm = sine(22050, 3.0, 2, 440.0);
    pcm[1000] = NAN;
    pcm[20001] = INFINITY;
    pcm[30002] = -INFINITY;
    pcm[40003] = std::numeric_limits<float>::max();
    const auto f = analyse(pcm, 22050, 2);
    CHECK(f && f->isValid() && allFinite(*f), "features");

    TEST_CASE("doubles");
    const std::vector<float> tone = sine(22050, 3.0, 2, 440.0);
    const std::vector<double> wide(tone.begin(), tone.end());
    TrackFeatureAnalyzer a(22050, tone.size() / 2);
    a.process(wide.data(), wide.size() / 2, 2);
    std::vector<FeaturePart> parts;
    parts.push_back(a.takePart());
    const auto d = TrackFeatureAnalyzer::finish(std::move(parts)), s = analyse(tone, 22050, 2);
    CHECK(d && s && largestDifference(d->track, s->track) < 1e-5 && d->spec == s->spec, "the same as floats");
}

void testLongTrack() {
    TEST_CASE("31 minutes");
    // One click in silence must survive the pooling
    const uint32_t rate = 4000;
    const double clickAt = 1000.0;
    std::vector<float> pcm((size_t)(rate * 31 * 60), 0.0f);
    for (size_t i = 0; i < 40; ++i) pcm[(size_t)(clickAt * rate) + i] = i % 2 ? 0.9f : -0.9f;
    const auto f = analyse(pcm, rate, 1, 0, { 3000001 });
    CHECK(f && f->isValid() && allFinite(*f), "features");
    if (!f) return;
    CHECK(f->fineRate == 30.0 && f->fineCount == 31 * 60 * 30 + 1, "pooled in pairs");
    size_t onset = 0, high = 0;
    uint8_t most = 0;
    for (size_t i = 0; i < f->fineCount; ++i) {
        if (f->fineFeat[i * 4 + 3] > 0.0f && onset == 0) onset = i;
        for (size_t b = 0; b < kFineBands; ++b) {
            if (f->fineSpec[i * kFineBands + b] > most) {
                most = f->fineSpec[i * kFineBands + b];
                high = i;
            }
        }
    }
    CHECK_NEAR((double)onset / f->fineRate, clickAt, 0.1, "the click's onset");
    CHECK(most > 50, "the click's spectrum");
    CHECK_NEAR((double)high / f->fineRate, clickAt, 0.1, "at its time");

    TEST_CASE("declared short, pooled late");
    const auto late = analyse(pcm, rate, 1, pcm.size() / 2);
    CHECK(late && late->fineRate == 30.0 && late->fineSpec == f->fineSpec, "the same fine spectrum");
}

std::vector<uint8_t> unpack(const std::vector<uint8_t>& blob) {
    uint32_t size = 0;
    std::memcpy(&size, blob.data(), 4);
    std::vector<uint8_t> raw(size);
    uLongf length = size;
    uncompress(raw.data(), &length, blob.data() + 4, (uLong)(blob.size() - 4));
    return raw;
}

std::vector<uint8_t> pack(const std::vector<uint8_t>& raw) {
    uLongf length = compressBound((uLong)raw.size());
    std::vector<uint8_t> blob(length + 4);
    const uint32_t size = (uint32_t)raw.size();
    std::memcpy(blob.data(), &size, 4);
    compress2(blob.data() + 4, &length, raw.data(), (uLong)raw.size(), 1);
    blob.resize(length + 4);
    return blob;
}

void testCodec() {
    TEST_CASE("round trip");
    const auto f = analyse(clicks(22050, 8.0, 2, 128.0, 0.1), 22050, 2);
    CHECK(f.has_value(), "features");
    if (!f) return;
    const std::vector<uint8_t> blob = encodeFeatures(*f);
    CHECK(!blob.empty(), "encodes");
    const auto back = decodeFeatures(blob.data(), blob.size());
    CHECK(back && back->isValid(), "decodes");
    if (!back) return;
    CHECK(back->duration == f->duration && back->bpm == f->bpm && back->beatOffset == f->beatOffset &&
          back->fineRate == f->fineRate && back->segmentCount == f->segmentCount, "numbers");
    CHECK(back->spec == f->spec && back->chroma == f->chroma && back->ssm == f->ssm &&
          back->fineSpec == f->fineSpec && back->segments == f->segments, "tables kept as they are");
    CHECK(largestDifference(back->fineFeat, f->fineFeat) < 2e-5, "fine features");
    CHECK(largestDifference(back->track, f->track) < 2e-4, "track");

    TEST_CASE("damaged");
    CHECK(!decodeFeatures(nullptr, 0), "nothing");
    for (size_t size : { (size_t)0, (size_t)3, (size_t)5, (size_t)60, blob.size() / 2, blob.size() - 1 }) {
        CHECK(!decodeFeatures(blob.data(), size), "cut short");
    }
    for (size_t at = 0; at < blob.size(); at += blob.size() / 23) {
        std::vector<uint8_t> bad = blob;
        bad[at] ^= 0x55;
        const auto decoded = decodeFeatures(bad.data(), bad.size());
        CHECK(!decoded || decoded->isValid(), "a changed byte");
    }
    // A sound zlib stream with wrong contents
    const std::vector<uint8_t> raw = unpack(blob);
    auto altered = [&raw](size_t offset, uint32_t value) {
        std::vector<uint8_t> bytes = raw;
        std::memcpy(bytes.data() + offset, &value, 4);
        const std::vector<uint8_t> packed = pack(bytes);
        return decodeFeatures(packed.data(), packed.size()).has_value();
    };
    CHECK(altered(0, 1), "repacking alone changes nothing");
    CHECK(!altered(0, 0) && !altered(0, 2), "another version");
    CHECK(!altered(4, 0) && !altered(4, 0xFFFFFFFFu) && !altered(4, 100), "wrong frame count");
    CHECK(!altered(8, 1000), "too many sections");
    CHECK(!altered(20, 0x7FF80000u), "a duration that isn't a number");
    CHECK(!altered(48, 0x7FC00000u), "a section that isn't a number");
    const std::vector<uint8_t> shorter(raw.begin(), raw.end() - 1);
    const std::vector<uint8_t> packed = pack(shorter);
    CHECK(!decodeFeatures(packed.data(), packed.size()), "short contents");

    TEST_CASE("invalid");
    CHECK(encodeFeatures(TrackFeatures()).empty(), "nothing to encode");
}

}  // namespace

int main() {
    testTempo();
    testSampleRates();
    testChannels();
    testSegments();
    testLengths();
    testOddSamples();
    testLongTrack();
    testCodec();
    return testsupport::summarize("TrackFeatureAnalyzer");
}
