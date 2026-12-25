//
//  ReferenceTests.cpp
//  core/bpm
//
//  The analysis from audio to stored grid against recorded results
//  (fixtures/results.txt): invented tracks at four sample rates, with a cut and
//  with a loose beat; the network's input and what is made of its output; the
//  tag texts. Whole numbers, texts and stored bytes have to be equal, the rest
//  within the tolerance given with each.
//
//  `ReferenceTests --record <file>` writes the results instead. Only for a
//  change that is meant to give other ones.
//

#include "TestHarness.h"
#include "bpm/BeatGridStore.h"
#include "bpm/BpmValue.h"
#include "bpm/LogMelSpectrogram.h"
#include "bpm/NetworkBeats.h"
#include "bpm/ResampleLowpass.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

using namespace jl::bpm;

namespace {

const double kTau = 6.283185307179586;

// ---------------------------------------------------------------------------
// The recorded lines: "name|value value ...", in the order they are asked for
// ---------------------------------------------------------------------------

struct Comparison {
    double worst = 0.0;     // infinite if a value is not a number
    double allowed = 0.0;
    bool passes() const { return worst <= allowed; }
};

// The tolerance is absolute, or a share of the largest recorded value: never of
// the new ones, which could then excuse themselves
enum class Tolerance { Absolute, ShareOfLargest };

Comparison compareValues(const std::vector<double> &values, const std::vector<double> &recorded, double tolerance, Tolerance kind) {
    Comparison out;
    double largest = 0.0;
    for (double v : recorded) largest = std::max(largest, std::fabs(v));
    out.allowed = kind == Tolerance::Absolute ? tolerance : tolerance * largest;
    for (size_t i = 0; i < std::min(values.size(), recorded.size()); i++) {
        const double difference = std::fabs(values[i] - recorded[i]);
        if (!(difference <= out.worst)) out.worst = std::isnan(difference) ? HUGE_VAL : difference;
    }
    return out;
}

class Reference {
public:
    bool open(const std::string &path, bool record) {
        record_ = record;
        file_.open(path, std::ios::binary | (record ? std::ios::out : std::ios::in));
        return file_.is_open();
    }

    void text(const std::string &name, const std::string &value) {
        std::string expected;
        if (!line(name, value, expected)) return;
        if (expected != value) printf("  got      %s\n  expected %s\n", value.c_str(), expected.c_str());
        CHECK(expected == value, "the recorded text");
    }

    void whole(const std::string &name, const std::vector<long long> &values) {
        std::string joined;
        for (long long v : values) joined += (joined.empty() ? "" : " ") + std::to_string(v);
        text(name, joined);
    }

    void within(const std::string &name, const std::vector<double> &values, double tolerance, Tolerance kind = Tolerance::Absolute) {
        std::string joined;
        for (double v : values) {
            char number[40];
            std::snprintf(number, sizeof number, "%.15g", v);
            joined += (joined.empty() ? "" : " ") + std::string(number);
        }
        std::string expected;
        if (!line(name, joined, expected)) return;
        std::istringstream in(expected);
        std::vector<double> recorded;
        for (std::string number; in >> number;) recorded.push_back(std::strtod(number.c_str(), nullptr));
        CHECK_EQ(values.size(), recorded.size(), "as many values as recorded");
        const Comparison result = compareValues(values, recorded, tolerance, kind);
        if (!result.passes()) printf("  %s: off by %.3g, tolerance %.3g\n", name.c_str(), result.worst, result.allowed);
        CHECK(result.passes(), "the recorded values");
    }

    void share(const std::string &name, const std::vector<double> &values, double tolerance) {
        within(name, values, tolerance, Tolerance::ShareOfLargest);
    }

    void finish() {
        std::string rest;
        if (!record_) CHECK(!std::getline(file_, rest), "nothing recorded that was not asked for");
    }

private:
    bool line(const std::string &name, const std::string &value, std::string &expected) {
        g_context = name;
        if (record_) {
            file_ << name << "|" << value << "\n";
            return false;
        }
        std::string got;
        const bool found = static_cast<bool>(std::getline(file_, got)) && got.compare(0, name.size() + 1, name + "|") == 0;
        CHECK(found, "the next recorded line has this name");
        if (found) expected = got.substr(name.size() + 1);
        return found;
    }

    std::fstream file_;
    bool record_ = false;
};

Reference reference;

template <typename T> std::vector<double> every(const std::vector<T> &values, size_t step) {
    std::vector<double> out;
    for (size_t i = 0; i < values.size(); i += step) out.push_back(static_cast<double>(values[i]));
    return out;
}

void testComparison() {
    g_context = "comparison";
    const std::vector<double> recorded = { 1.0, -4.0, 0.0 };
    auto passes = [&](const std::vector<double> &values) { return compareValues(values, recorded, 0.01, Tolerance::ShareOfLargest).passes(); };
    CHECK(passes({ 1.039, -4.0, 0.0 }), "within 1% of the largest recorded value");
    CHECK(!passes({ 1.041, -4.0, 0.0 }), "beyond it");
    CHECK(!passes({ HUGE_VAL, -4.0, 0.0 }), "an infinite value doesn't widen the tolerance");
    CHECK(!passes({ 1.0, -4.041, 0.0 }), "nor does a larger one");
    CHECK(!passes({ 1.0, -4.0, std::nan("") }), "not a number");
}

// ---------------------------------------------------------------------------
// Invented tracks
// ---------------------------------------------------------------------------

struct Rng {
    uint32_t s;
    double next() {  // -1..1
        s = s * 1664525u + 1013904223u;
        return static_cast<double>(s >> 8) / 8388608.0 - 1.0;
    }
};

struct Song {
    std::string name;
    double rate = 44100.0;
    double bpm = 128.0;
    double cutAt = 0.0;         // the beats from here on come `cutBy` later
    double cutBy = 0.0;
    double loose = 0.0;         // seconds a beat may be off
    double seconds = 72.0;
};

std::vector<double> beatsOf(const Song &song) {
    std::vector<double> out;
    Rng rng{ 31 };
    for (int j = 0; 0.08 + j * 60.0 / song.bpm < song.seconds - 0.3; j++) {
        const double t = 0.08 + j * 60.0 / song.bpm;
        out.push_back(t + (song.cutAt > 0.0 && t >= song.cutAt ? song.cutBy : 0.0) + song.loose * rng.next());
    }
    return out;
}

// Two channels: a kick on each beat, a hat between two, a pad for every other
// eight bars from beat 1 on
std::vector<double> render(const Song &song) {
    const size_t frames = static_cast<size_t>(song.seconds * song.rate);
    std::vector<double> out(frames * 2);
    Rng rng{ 20261224 };
    for (double &v : out) v = 0.002 * rng.next();
    auto add = [&](double at, double length, double left, double right, auto sample) {
        const size_t start = static_cast<size_t>(at * song.rate), count = static_cast<size_t>(length * song.rate);
        for (size_t i = 0; i < count && start + i < frames; i++) {
            const double v = sample(static_cast<double>(i) / song.rate);
            out[2 * (start + i)] += left * v;
            out[2 * (start + i) + 1] += right * v;
        }
    };
    const std::vector<double> beats = beatsOf(song);
    const double beat = 60.0 / song.bpm;
    for (size_t j = 0; j < beats.size(); j++) {
        add(beats[j], 0.25, 0.7, 0.7, [&](double s) { return std::exp(-s / 0.06) * std::sin(kTau * (55.0 + 90.0 * std::exp(-s / 0.02)) * s); });
        add(beats[j] + beat / 2, 0.05, 0.12, 0.2, [&](double s) { return std::exp(-s / 0.012) * rng.next(); });
        if (j % 4 == 1 && (j / 32) % 2 == 1) {
            add(beats[j], 4 * beat, 0.1, 0.07, [&](double s) { return std::sin(kTau * 660.0 * s) + 0.5 * std::sin(kTau * 990.0 * s); });
        }
    }
    return out;
}

// What a network could say of the track: late and early by turns, less sure at
// the start, a downbeat every four beats
RawBeats heardBy(const Song &song) {
    RawBeats out;
    Rng rng{ 5 };
    const std::vector<double> beats = beatsOf(song);
    for (size_t j = 0; j < beats.size(); j++) {
        out.beats.push_back(beats[j] + (j % 64 < 32 ? 0.011 : -0.008) + 0.002 * rng.next());
        out.confidence.push_back(j < 12 ? 0.62f : 0.985f);
        if (j % 4 == 1) out.downbeats.push_back(out.beats.back());
    }
    out.source = BeatSource::BeatThis;
    return out;
}

void bars(const std::string &name, const std::vector<BarStat> &bars) {
    std::vector<long long> offsets, matched, pulse, flags;
    for (const BarStat &b : bars) {
        offsets.push_back(b.offset_ms);
        matched.push_back(b.matched);
        pulse.push_back(b.pulse);
        flags.push_back(b.flags);
    }
    reference.whole(name + " offsets", offsets);
    reference.whole(name + " matched", matched);
    reference.whole(name + " pulse", pulse);
    reference.whole(name + " flags", flags);
}

void grid(const std::string &name, const BeatGrid &grid, uint8_t source) {
    const StoredGrid stored = toStored(grid);
    std::vector<double> tempos = { stored.summary.bpm }, times = { stored.summary.anchor_seconds };
    std::vector<double> confidences = { stored.summary.tempo_strength, stored.summary.phrase_confidence, grid.barConfidence };
    std::vector<long long> numbers = { stored.available, grid.uncertain, stored.summary.bar_phase, stored.summary.phrase_phase_bars, stored.summary.source };
    for (const auto &r : stored.regions) {
        times.push_back(r.start_seconds);
        times.push_back(r.beat_seconds);
        numbers.push_back(r.beat_count);
        numbers.push_back(r.flags);
    }
    for (const auto &s : stored.sections) {
        tempos.push_back(s.bpm);
        times.push_back(s.start_seconds);
        times.push_back(s.anchor_seconds);
        confidences.push_back(s.phrase_confidence);
        for (long long v : { static_cast<long long>(s.bar_phase), static_cast<long long>(s.phrase_phase_bars),
                             static_cast<long long>(s.first_bar), static_cast<long long>(s.bar_count) }) {
            numbers.push_back(v);
        }
    }
    reference.whole(name + " numbers", numbers);
    reference.within(name + " tempos", tempos, 1e-6);
    reference.within(name + " times", times, 1e-6);
    reference.within(name + " confidences", confidences, 1e-5);
    reference.within(name + " beats", every(grid.beats, 7), 1e-6);
    reference.within(name + " locked", { lockedShare(stored.bars, source) }, 1e-12);
    bars(name + " bars", stored.bars);
    bars(name + " section bars", stored.sectionBars);
    reference.whole(name + " stored bytes", { static_cast<long long>(encodeStoredGrid(stored).size()) });
}

void testSongs() {
    std::vector<Song> songs(6);
    const double rates[4] = { 22050.0, 44100.0, 48000.0, 96000.0 };
    for (size_t i = 0; i < 4; i++) {
        songs[i].rate = rates[i];
        songs[i].name = "steady " + std::to_string(static_cast<int>(rates[i]));
    }
    songs[4].name = "cut";
    songs[4].cutAt = 34.0;
    songs[4].cutBy = 0.170;
    songs[5].name = "loose";
    songs[5].bpm = 93.7;
    songs[5].loose = 0.009;
    for (const Song &song : songs) {
        const std::vector<double> audio = render(song);
        OnsetEnvelope envelope(song.rate);
        for (size_t at = 0; at < audio.size() / 2; at += 1152) {
            envelope.addInterleaved(audio.data() + 2 * at, std::min<size_t>(1152, audio.size() / 2 - at), 2);
        }
        const double fps = envelope.framesPerSecond(), first = envelope.firstFrameSeconds(), seconds = envelope.secondsAdded();
        reference.whole(song.name + " frames", { static_cast<long long>(envelope.values().size()) });
        reference.within(song.name + " rate", { fps, first, seconds }, 1e-12);
        reference.share(song.name + " envelope", every(envelope.values(), 43), 1e-6);
        for (size_t b = 0; b < 3; b++) {
            reference.share(song.name + " band " + std::to_string(b), every(envelope.bands()[b], 97), 1e-6);
        }
        const TempoResult tempo = estimateTempo(envelope.values(), fps);
        reference.whole(song.name + " tempo found", { tempo.valid });
        reference.within(song.name + " tempo", { tempo.bpm, tempo.strength }, 1e-5);

        grid(song.name + " classic", analyseBeatGrid(envelope.values(), envelope.bands(), fps, first, seconds), 0);
        BeatGridHints hints;
        hints.tagBpm = song.bpm / 2.0;
        grid(song.name + " half tag", analyseBeatGrid(envelope.values(), envelope.bands(), fps, first, seconds, hints), 0);
        const BeatGrid network = analyseNetworkBeatGrid(heardBy(song), envelope.values(), envelope.bands(), fps, first, seconds);
        grid(song.name + " network", network, 1);
        reference.within(song.name + " network tempo", { networkTempo(network).bpm, networkTempo(network).strength }, 1e-6);
    }
}

// ---------------------------------------------------------------------------
// Around the network
// ---------------------------------------------------------------------------

std::vector<float> sweep(double rate, double seconds) {
    std::vector<float> out(static_cast<size_t>(rate * seconds));
    Rng rng{ 8 };
    for (size_t i = 0; i < out.size(); i++) {
        const double t = static_cast<double>(i) / rate;
        out[i] = static_cast<float>(0.4 * std::sin(kTau * (60.0 + 2600.0 * t) * t) + 0.2 * std::sin(kTau * 220.0 * t) + 0.03 * rng.next());
    }
    return out;
}

void testNetworkInput() {
    for (int factor : { 1, 2, 4 }) {
        const std::vector<float> in = sweep(22050.0 * factor, 2.0);
        ResampleLowpass lowpass(factor);
        std::vector<float> out;
        for (size_t at = 0; at < in.size(); at += 1000) lowpass.process(in.data() + at, std::min<size_t>(1000, in.size() - at), out);
        lowpass.finish(out);
        const std::string name = "lowpass " + std::to_string(factor);
        reference.whole(name + " samples", { static_cast<long long>(out.size()), static_cast<long long>(lowpass.taps().size()) });
        reference.within(name + " taps", every(lowpass.taps(), 5), 1e-14);
        reference.within(name, every(out, 61), 5e-7);
    }
    const std::vector<float> in = sweep(kMelSampleRate, 4.0);
    LogMelSpectrogram mel;
    mel.add(in.data(), in.size());
    mel.finish();
    const std::vector<float> frames = mel.take();
    reference.whole("mel values", { static_cast<long long>(frames.size()) });
    reference.within("mel", every(frames, 19), 2e-6);
}

void testNetworkOutput() {
    // Logits like the network's: a peak each half second, some of two frames,
    // some under the threshold
    std::vector<float> beat(3100), down(3100);
    Rng rng{ 12 };
    for (size_t i = 0; i < beat.size(); i++) {
        const double near1 = std::fabs(std::remainder(static_cast<double>(i) - 13.3, 23.4));
        const double near4 = std::fabs(std::remainder(static_cast<double>(i) - 14.1, 93.6));
        beat[i] = static_cast<float>(6.0 - 3.0 * near1 + 0.8 * rng.next());
        down[i] = static_cast<float>(4.0 - 2.5 * near4 + 0.8 * rng.next());
    }
    beat[600] = beat[601] = 7.0f;
    const std::vector<double> peaks = pickPeaks(beat);
    reference.within("peaks", peaks, 1e-9);
    const RawBeats raw = networkBeats(beat, down);
    reference.whole("network counts", { static_cast<long long>(raw.beats.size()), static_cast<long long>(raw.downbeats.size()) });
    reference.within("network beats", raw.beats, 1e-9);
    reference.within("network downbeats", raw.downbeats, 1e-9);
    reference.within("network confidence", every(raw.confidence, 1), 1e-6);
    for (int frames : { 0, 1, 1488, 1489, 4470, 30001 }) {
        std::vector<long long> starts;
        for (auto s : networkChunkStarts(frames)) starts.push_back(s);
        reference.whole("chunks of " + std::to_string(frames), starts);
    }
}

// ---------------------------------------------------------------------------
// Stored bytes and tag texts
// ---------------------------------------------------------------------------

std::string hex(const std::vector<uint8_t> &bytes) {
    std::string out;
    for (uint8_t b : bytes) {
        out += "0123456789abcdef"[b >> 4];
        out += "0123456789abcdef"[b & 15];
    }
    return out;
}

void testStoredBytes() {
    reference.text("blob without a grid", hex(encodeStoredGrid(toStored(BeatGrid()))));
    BeatGrid g;
    g.valid = true;
    g.bpm = 400.0 / 3.0;
    g.anchorSeconds = 0.21875;
    g.tempoStrength = 0.83f;
    g.barPhase = 3;
    g.phrasePhaseBars = -1;
    g.phraseConfidence = 0.12f;
    BeatRegion quiet, unsure;
    quiet.startSeconds = 0.21875; quiet.beatSeconds = 0.45; quiet.beatCount = 40; quiet.quiet = true;
    unsure.startSeconds = 18.3; unsure.beatSeconds = 0.4501; unsure.beatCount = 7; unsure.unsure = true;
    g.regions = { quiet, unsure };
    for (int i = 0; i < 9; i++) {
        g.bars.push_back({ static_cast<int8_t>(30 * i - 127), static_cast<uint8_t>(i % 5), static_cast<uint8_t>(i * 31), static_cast<uint8_t>(i % 4) });
    }
    reference.text("blob of one grid", hex(encodeStoredGrid(toStored(g))));
    g.source = BeatSource::BeatThis;
    GridSection a, b;
    a.bpm = 133.0; a.anchorSeconds = 0.2; a.barPhase = 0; a.phrasePhaseBars = 7; a.phraseConfidence = 0.9f;
    a.bars.assign(g.bars.begin(), g.bars.begin() + 4);
    b.startSeconds = 18.3; b.bpm = 0.5; b.anchorSeconds = 18.31;
    b.bars.assign(g.bars.begin() + 4, g.bars.end());
    g.sections = { a, b };
    reference.text("blob of two sections", hex(encodeStoredGrid(toStored(g))));
}

void testTagTexts() {
    const char *texts[] = { "128", "128.00", "127,5", " 96\t", "\n174 BPM\r", "174bpm", "174 bPm ", "0.5", ".5", "5.", "5,", "007", "999.999",
                            "999.9999999999999999", "0.0001", "0", "0.0", "1000", "1000.0", "", " ", "BPM", "bpm bpm", "12 bpm bpm", "abc", "12a",
                            "1.2.3", "1,2.3", ".", ",", "-120", "+120", "1e3", "0x10", "inf", "nan", "1 28", "12\xC2\xA0", "\xEF\xBC\x91\xEF\xBC\x92",
                            "128.123456789012345678901234567", "00000000000000000000000000000120", "000000000000000000000000000000120" };
    for (size_t i = 0; i < std::size(texts); i++) {
        const std::optional<double> value = parseBpm(texts[i]);
        const std::string name = "tag " + std::to_string(i);
        reference.whole(name + " read", { value.has_value() });
        if (value) reference.within(name, { *value }, 1e-12);
    }
    std::string rounded, exact, shown;
    for (double v : { 0.04, 0.05, 0.25, 0.5, 1.5, 2.5, 62.25, 62.35, 62.75, 87.5, 99.95, 99.96, 116.04, 116.05, 116.06, 127.449, 127.45, 127.5,
                      127.86, 128.0, 128.04999, 174.65, 200.15, 333.3333333333333, 999.94, 999.95, 999.99, 1000.0, 2048.5, 131072.25, 1e15 }) {
        rounded += formatBpmTag(v) + " ";
        exact += formatBpmExact(v) + " ";
        shown += formatBpmDisplay(v) + " ";
    }
    for (int tenths = 500; tenths < 2200; tenths += 7) {
        const double v = tenths / 20.0;   // every other one is a tie
        rounded += formatBpmTag(v) + " ";
        exact += formatBpmExact(v) + " ";
        shown += formatBpmDisplay(v) + " ";
    }
    reference.text("tag texts", rounded);
    reference.text("exact texts", exact);
    reference.text("shown texts", shown);
    std::vector<long long> relations;
    for (double tag : { 30.0, 64.0, 87.0, 128.0, 174.0 }) {
        for (double estimate = 14.0; estimate < 400.0; estimate += 1.75) relations.push_back(static_cast<long long>(compareBpm(tag, estimate)));
    }
    reference.whole("relations", relations);
}

} // namespace

int main(int argc, char **argv) {
    const bool record = argc == 3 && std::strcmp(argv[1], "--record") == 0;
    const std::string path = record ? argv[2] : JL_FIXTURES "/results.txt";
    if (!reference.open(path, record)) {
        printf("TESTS FAILED: can't open %s\n", path.c_str());
        return 1;
    }
    testComparison();
    testSongs();
    testNetworkInput();
    testNetworkOutput();
    testStoredBytes();
    testTagTexts();
    reference.finish();
    if (record) return 0;
    TEST_MAIN_END();
}
