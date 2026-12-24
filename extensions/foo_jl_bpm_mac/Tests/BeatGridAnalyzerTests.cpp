//
//  BeatGridAnalyzerTests.cpp
//  foo_jl_bpm_mac
//
//  The beat grid on synthetic audio: click tracks (steady, jittered, with a
//  phase jump, a tempo ramp, a silence), band energies on pure tones, and
//  the constant-region and BPM-snapping stages on hand-made beat lists.
//  These check the mechanics; accuracy on real music is the library pass.
//
// TEST_DEPS: src/Core/TempoEstimator.cpp
//
// Also the network path (analyseNetworkBeatGrid) on hand-made network beats.
//

#include "TestHarness.h"
#include "../src/Core/BeatGridAnalyzer.h"

#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <utility>
#include <vector>

using namespace bpm;

namespace {

const double kPi = 3.14159265358979323846;
const double kRate = 44100.0;

struct Rng {
    uint32_t s;
    double next() {  // -1..1
        s = s * 1664525u + 1013904223u;
        return static_cast<double>(s >> 8) / 8388608.0 - 1.0;
    }
};

struct Track {
    double seconds = 180.0;
    std::vector<double> clicks;                         // true onsets, seconds
    std::vector<std::pair<double, double>> silences;    // digital silence, seconds
};

// Mono audio: a decaying noise burst at every click over a low noise floor
std::vector<float> render(const Track &t) {
    const size_t frames = static_cast<size_t>(t.seconds * kRate);
    std::vector<float> mono(frames);
    Rng rng{ 4242 };
    for (auto &v : mono) v = static_cast<float>(0.01 * rng.next());
    for (double c : t.clicks) {
        const auto start = static_cast<size_t>(std::llround(c * kRate));
        for (size_t i = 0; i < static_cast<size_t>(0.12 * kRate) && start + i < frames; i++) {
            mono[start + i] += static_cast<float>(0.8 * std::exp(-static_cast<double>(i) / kRate / 0.02) * rng.next());
        }
    }
    for (const auto &s : t.silences) {
        for (size_t i = static_cast<size_t>(s.first * kRate); i < std::min(frames, static_cast<size_t>(s.second * kRate)); i++) {
            mono[i] = 0.0f;
        }
    }
    return mono;
}

std::vector<double> steadyClicks(double bpm, double seconds, double first = 0.05) {
    std::vector<double> out;
    for (double t = first; t < seconds - 0.2; t += 60.0 / bpm) out.push_back(t);
    return out;
}

BeatGrid analyse(const Track &t, const BeatGridHints &hints = {}) {
    const std::vector<float> audio = render(t);
    OnsetEnvelope env(kRate);
    for (size_t pos = 0; pos < audio.size(); pos += 4096) {
        env.addInterleaved(audio.data() + pos, std::min<size_t>(4096, audio.size() - pos), 1);
    }
    return analyseBeatGrid(env.values(), env.bands(), env.framesPerSecond(), env.firstFrameSeconds(), t.seconds, hints);
}

std::vector<PhraseState> phrases(const BeatGrid &g, size_t barsPerPhrase = 8) {
    std::vector<PhraseState> out;
    for (size_t b = 0; b < g.bars.size(); b += barsPerPhrase) {
        out.push_back(classifyPhrase(g.bars.data() + b, std::min(barsPerPhrase, g.bars.size() - b),
                                         static_cast<uint8_t>(g.source)));
    }
    return out;
}

const char *name(PhraseState s) {
    switch (s) {
        case PhraseState::Locked: return "L";
        case PhraseState::Drifting: return "D";
        case PhraseState::Broken: return "B";
        case PhraseState::NoPulse: return "-";
        case PhraseState::Reanchor: return "R";
    }
    return "?";
}

void printPhrases(const std::vector<PhraseState> &p) {
    printf("    phrases: ");
    for (PhraseState s : p) printf("%s", name(s));
    printf("\n");
}

// Signed distance (grid - click) of each click to its nearest grid beat
std::vector<double> phaseErrors(const BeatGrid &g, const std::vector<double> &clicks) {
    std::vector<double> out;
    const double beat = g.beatSeconds();
    for (double c : clicks) out.push_back(g.beatTime(std::llround((c - g.anchorSeconds) / beat)) - c);
    return out;
}

// A section's phrases from its bar 0, as the tests count them
std::vector<PhraseState> sectionPhrases(const GridSection &s, BeatSource source, size_t barsPerPhrase = 8) {
    std::vector<PhraseState> out;
    for (size_t b = 0; b < s.bars.size(); b += barsPerPhrase) {
        out.push_back(classifyPhrase(s.bars.data() + b, std::min(barsPerPhrase, s.bars.size() - b),
                                         static_cast<uint8_t>(source)));
    }
    return out;
}

// Phrases that are not Locked, the section's last (partial) one aside
size_t unlockedBeforeLast(const std::vector<PhraseState> &p) {
    size_t n = 0;
    for (size_t i = 0; i + 1 < p.size(); i++) n += p[i] != PhraseState::Locked;
    return n;
}

// Worst distance of the clicks in [from, to) to the section's grid
double worstSectionError(const GridSection &s, const std::vector<double> &clicks, double from, double to) {
    const double beat = 60.0 / s.bpm;
    double worst = 0.0, at = 0.0;
    for (double c : clicks) {
        if (c < from || c >= to) continue;
        const double t = s.anchorSeconds + std::round((c - s.anchorSeconds) / beat) * beat;
        if (std::fabs(t - c) > worst) { worst = std::fabs(t - c); at = c; }
    }
    if (worst >= 0.005) printf("    section %.3f BPM anchor %.4f: worst %.2f ms at %.3f s\n", s.bpm, s.anchorSeconds, worst * 1000, at);
    return worst;
}

size_t stableCount(const BeatGrid &g) {
    size_t n = 0;
    for (const BeatRegion &r : g.regions) n += r.stable();
    return n;
}

// --- Band energies ---------------------------------------------------------

void testBands() {
    for (double hz : { 100.0, 1000.0, 8000.0 }) {
        char ctx[48];
        std::snprintf(ctx, sizeof ctx, "bands %.0f Hz", hz);
        g_context = ctx;
        std::vector<float> tone(static_cast<size_t>(2.0 * kRate));
        for (size_t i = 0; i < tone.size(); i++) tone[i] = static_cast<float>(0.5 * std::sin(2.0 * kPi * hz * i / kRate));
        OnsetEnvelope env(kRate);
        env.addInterleaved(tone.data(), tone.size(), 1);
        double sums[3] = {};
        for (int b = 0; b < 3; b++) {
            for (float v : env.bands()[b]) sums[b] += v;
        }
        CHECK(env.bands()[0].size() == env.values().size(), "one band value per envelope frame");
        const int expected = hz < kBandLowHz ? 0 : hz < kBandHighHz ? 1 : 2;
        const double total = sums[0] + sums[1] + sums[2];
        CHECK(total > 0.0, "energy");
        if (total > 0.0) {
            if (sums[expected] / total < 0.99) printf("    shares %.3f %.3f %.3f\n", sums[0] / total, sums[1] / total, sums[2] / total);
            CHECK(sums[expected] / total >= 0.99, "the tone lands in exactly one band");
        }
    }
}

// --- Stage 4 on hand-made beats ------------------------------------------

std::vector<double> grid(size_t count, double length, double first = 1.0) {
    std::vector<double> b;
    for (size_t i = 0; i < count; i++) b.push_back(first + i * length);
    return b;
}

void testConstantRegions() {
    g_context = "regions";
    {
        const auto r = detail::constantRegions(grid(100, 0.5));
        CHECK_EQ(r.size(), 1, "a straight grid is one region");
        if (!r.empty()) {
            CHECK_EQ(r[0].beatCount, 99, "of 99 beats");
            CHECK(std::fabs(r[0].beatSeconds - 0.5) < 1e-12, "at its beat length");
        }
    }
    {
        auto b = grid(100, 0.5);
        b[50] += 0.03;
        CHECK_EQ(detail::constantRegions(b).size(), 1, "one outlier is tolerated");
    }
    {
        auto b = grid(100, 0.5);
        b[40] += 0.03;
        b[60] += 0.03;
        CHECK(detail::constantRegions(b).size() > 1, "two outliers split the region");
    }
    {
        // A 20 ms bow: every beat within 13 ms of the fitted grid, but the
        // running error passes 100 ms
        auto b = grid(100, 0.5);
        for (size_t i = 0; i < b.size(); i++) b[i] += 0.02 * std::sin(kPi * i / 99.0);
        CHECK(detail::constantRegions(b).size() > 1, "steady drift over 100 ms splits it");
        // A 10 ms bow stays within 7 ms of the fitted grid and 70 ms of running error
        auto gentle = grid(100, 0.5);
        for (size_t i = 0; i < gentle.size(); i++) gentle[i] += 0.01 * std::sin(kPi * i / 99.0);
        CHECK_EQ(detail::constantRegions(gentle).size(), 1, "a gentle bow is one region");
    }
    {
        // The reason for the least-squares length: an end beat 1 ms off does
        // not break a long region
        auto b = grid(521, 60.0 / 174.0);
        b.back() -= 0.001;
        CHECK_EQ(detail::constantRegions(b).size(), 1, "a 1 ms end beat keeps 520 beats one region");
    }
    {
        auto b = grid(100, 0.5);
        b[1] += 0.03;
        const auto r = detail::constantRegions(b);
        CHECK(!r.empty() && !r[0].stable(), "the beat after a region's start must sit on the grid");
    }
    {
        const auto r = detail::constantRegions(grid(15, 0.5));
        CHECK(r.size() == 1 && !r[0].stable(), "under 16 beats is unstable");
        CHECK(!detail::masterGrid(r, grid(15, 0.5)).valid, "and anchors no grid");
    }
}

void testSnap() {
    g_context = "snap";
    CHECK_FLOAT_EQ(detail::snapBpm(119.9, 120.004, 120.1), 120.0, "whole BPM first");
    CHECK_FLOAT_EQ(detail::snapBpm(84.3, 84.5, 84.7), 84.5, "half BPM under 85");
    CHECK_FLOAT_EQ(detail::snapBpm(133.3, 133.34, 133.4), 400.0 / 3.0, "2/3 steps over 127");
    CHECK_FLOAT_EQ(detail::snapBpm(100.3, 100.33, 100.36), 301.0 / 3.0, "then thirds");
    CHECK_FLOAT_EQ(detail::snapBpm(120.08, 120.083, 120.09), 1441.0 / 12.0, "then twelfths");
    CHECK_FLOAT_EQ(detail::snapBpm(120.051, 120.0515, 120.052), 120.0515, "else the raw value");
}

void testHints() {
    g_context = "hints";
    CHECK_FLOAT_EQ(detail::applyHints(87.0, { 174.0, 0.0 }), 174.0, "a tag at double tempo doubles");
    CHECK_FLOAT_EQ(detail::applyHints(140.0, { 70.5, 0.0 }), 70.0, "half tempo within 4%");
    CHECK_FLOAT_EQ(detail::applyHints(120.0, { 100.0, 0.0 }), 120.0, "a tag far off is ignored");
    CHECK_FLOAT_EQ(detail::applyHints(87.0, { 0.0, 172.0 }), 174.0, "TIDAL when there is no tag");
}

// --- Click tracks ------------------------------------------------------------

void testClickTracks() {
    for (double tempo : { 120.0, 128.0, 174.0 }) {
        char ctx[48];
        std::snprintf(ctx, sizeof ctx, "clicks %.0f", tempo);
        g_context = ctx;
        Track t;
        t.clicks = steadyClicks(tempo, t.seconds);
        // 174 vs 87 is the prior's call (TempoEstimatorTests); the tag settles it
        const BeatGrid g = analyse(t, tempo == 174.0 ? BeatGridHints{ 174.0, 0.0 } : BeatGridHints{});
        CHECK(g.valid, "valid grid");
        if (!g.valid) continue;
        if (std::fabs(g.bpm - tempo) > 0.01) printf("    bpm %.4f\n", g.bpm);
        CHECK(std::fabs(g.bpm - tempo) <= 0.01, "BPM within 0.01");
        double mean = 0.0, worst = 0.0;
        const std::vector<double> errors = phaseErrors(g, t.clicks);
        for (double e : errors) { mean += e; worst = std::max(worst, std::fabs(e)); }
        mean /= errors.size();
        printf("    %s: phase %+.2f ms mean, %.2f ms worst; %zu regions\n", ctx, mean * 1000, worst * 1000, g.regions.size());
        CHECK(worst <= 0.005, "phase within 5 ms");
        if (g.regions.size() != 1) {
            for (const BeatRegion &r : g.regions) printf("    region %.3f s, %u beats of %.4f ms\n", r.startSeconds, r.beatCount, r.beatSeconds * 1000);
        }
        CHECK_EQ(g.regions.size(), 1, "one region");
        bool locked = true;
        for (PhraseState s : phrases(g)) locked &= s == PhraseState::Locked;
        if (!locked) printPhrases(phrases(g));
        CHECK(locked, "every phrase Locked");
        CHECK(!g.uncertain, "a steady beat is certain");
        CHECK(g.barPhase == -1, "identical clicks: no bar phase to claim");
        CHECK(!networkTempo(g).valid, "classic grid: tag tempo from estimateTempo instead");
        CHECK(g.sections.empty(), "one grid throughout: no sections");
    }
}

void testJitter() {
    g_context = "jitter";
    Track t;
    Rng rng{ 99 };
    for (double c : steadyClicks(128.0, t.seconds)) t.clicks.push_back(c + 0.012 * rng.next());
    const BeatGrid g = analyse(t);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    // Usually one region; the 100 ms drift sum sometimes splits iid jitter
    // (3 of 12 seeds), which stays on one grid and is not flagged
    printf("    jitter: bpm %.3f, %zu regions (%zu stable)\n", g.bpm, g.regions.size(), stableCount(g));
    CHECK(std::fabs(g.bpm - 128.0) <= 0.01, "BPM within 0.01");
    bool locked = true;
    for (PhraseState s : phrases(g)) locked &= s == PhraseState::Locked;
    if (!locked) printPhrases(phrases(g));
    CHECK(locked, "every phrase Locked");
}

void testPhaseJump() {
    g_context = "phase jump";
    Track t;
    for (double c : steadyClicks(128.0, t.seconds)) t.clicks.push_back(c >= 60.0 ? c + 0.040 : c);
    const BeatGrid g = analyse(t);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    CHECK_EQ(stableCount(g), 2, "two stable regions");
    const std::vector<PhraseState> p = phrases(g);
    printPhrases(p);

    // The region start is flagged in the bar that holds the jump: the first shifted click
    double firstShifted = 0.0;
    for (double c : t.clicks) {
        if (c >= 60.0) { firstShifted = c; break; }
    }
    const size_t jumpBar = static_cast<size_t>(std::llround((firstShifted - g.anchorSeconds) / g.beatSeconds())) / 4;
    bool flagged = false;
    for (size_t b = 0; b < g.bars.size(); b++) {
        if (g.bars[b].flags & kBarRegionStart) flagged |= b + 1 >= jumpBar && b <= jumpBar + 1;
    }
    CHECK(flagged, "Re-anchor at the jump");

    // The master grid sits on the longer side (after the jump); the other
    // side is Broken on it, phrase for phrase
    const size_t jumpPhrase = jumpBar / 8;
    bool before = true, after = true;
    for (size_t i = 0; i < p.size(); i++) {
        if (i < jumpPhrase) before &= p[i] == PhraseState::Broken;
        if (i > jumpPhrase) after &= p[i] == PhraseState::Locked;
    }
    CHECK(p.size() > jumpPhrase && p[jumpPhrase] == PhraseState::Reanchor, "the phrase with the jump re-anchors");
    CHECK(before, "phrases off the master grid are Broken");
    CHECK(after, "phrases on it are Locked");

    // Sections: each side on its own grid, Locked on it
    CHECK_EQ(g.sections.size(), 2, "two sections");
    if (g.sections.size() != 2) return;
    const GridSection &a = g.sections[0], &b = g.sections[1];
    CHECK(a.startSeconds == 0.0, "the first section starts the track");
    CHECK(std::fabs(b.startSeconds - firstShifted) <= kBeatTolerance, "the second starts at the jump");
    CHECK(std::fabs(b.anchorSeconds - firstShifted) <= 0.005, "its beat 0 is the first shifted click");
    CHECK(worstSectionError(a, t.clicks, 0.0, b.startSeconds - kBeatTolerance) < 0.005, "clicks before the jump on the first grid");
    CHECK(worstSectionError(b, t.clicks, b.startSeconds, t.seconds) < 0.005, "clicks after it on the second");
    const std::vector<PhraseState> pa = sectionPhrases(a, g.source), pb = sectionPhrases(b, g.source);
    printPhrases(pa);
    printPhrases(pb);
    CHECK_EQ(unlockedBeforeLast(pa), 0, "first section Locked");
    CHECK_EQ(unlockedBeforeLast(pb), 0, "second section Locked");
    bool flags = false;
    for (const GridSection &sec : g.sections) {
        for (const BarStat &bar : sec.bars) flags |= (bar.flags & kBarRegionStart) != 0;
    }
    CHECK(!flags, "sections carry no re-anchor flags: they start where a grid does");
}

void testRamp() {
    g_context = "tempo ramp";
    Track t;
    for (double c = 0.05, bpm = 126.0; c < t.seconds - 0.2; c += 60.0 / bpm) {
        t.clicks.push_back(c);
        bpm = 126.0 + 4.0 * c / t.seconds;
    }
    const BeatGrid g = analyse(t);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    const std::vector<PhraseState> p = phrases(g);
    printPhrases(p);
    size_t locked = 0, drifting = 0;
    for (PhraseState s : p) { locked += s == PhraseState::Locked; drifting += s == PhraseState::Drifting; }
    CHECK(locked > 0, "Locked near the anchor");
    CHECK(drifting > 0, "Drifting away from it");
    CHECK(p.front() == PhraseState::Broken || p.back() == PhraseState::Broken, "Broken towards an end");
}

void testSilence() {
    // 20 s as the spec has it. Longer ones leave stable regions of tracker
    // beats in the silence (60 s) or where it re-syncs as the silence ends
    // (40 s); neither may read as a new grid
    const double from = 70.0;
    for (double length : { 20.0, 40.0, 60.0 }) {
        char ctx[48];
        std::snprintf(ctx, sizeof ctx, "silence %.0f s", length);
        g_context = ctx;
        Track t;
        t.clicks = steadyClicks(128.0, t.seconds);
        t.silences.push_back({ from, from + length });
        const BeatGrid g = analyse(t);
        CHECK(g.valid, "valid grid");
        if (!g.valid) continue;
        CHECK(std::fabs(g.bpm - 128.0) <= 0.01, "BPM within 0.01");
        const std::vector<PhraseState> p = phrases(g, 4);
        printPhrases(p);
        const double phraseLength = 16 * g.beatSeconds();
        bool silentNoPulse = true, noBroken = true, afterLocked = true, noReanchor = true;
        for (size_t i = 0; i < p.size(); i++) {
            const double t0 = g.anchorSeconds + i * phraseLength, t1 = t0 + phraseLength;
            if (t0 >= from && t1 <= from + length) silentNoPulse &= p[i] == PhraseState::NoPulse;
            if (t0 >= from + length) afterLocked &= p[i] == PhraseState::Locked;
            noBroken &= p[i] != PhraseState::Broken;
            noReanchor &= p[i] != PhraseState::Reanchor;
        }
        CHECK(silentNoPulse, "No pulse in the silence");
        CHECK(noBroken, "never Broken");
        CHECK(afterLocked, "the grid continues across it");
        CHECK(noReanchor, "and does not re-anchor after it");
    }
}

// 40 s with the clicks on the off-beats only (an off-beat bassline before
// the kick comes in): nothing on the beats to judge the grid by, so no
// pulse there, never broken
void testOffbeatSection() {
    g_context = "off-beat section";
    Track t;
    for (double c : steadyClicks(128.0, t.seconds)) t.clicks.push_back(c >= 60.0 && c < 100.0 ? c + 30.0 / 128.0 : c);
    const BeatGrid g = analyse(t);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    CHECK(std::fabs(g.bpm - 128.0) <= 0.01, "BPM within 0.01");
    const std::vector<PhraseState> p = phrases(g, 4);
    printPhrases(p);
    const double phraseLength = 16 * g.beatSeconds();
    const double barsFrom = g.beatTime(g.firstBarBeat());
    bool noBroken = true, inside = true, afterLocked = true;
    for (size_t i = 0; i < p.size(); i++) {
        const double t0 = barsFrom + i * phraseLength, t1 = t0 + phraseLength;
        noBroken &= p[i] != PhraseState::Broken && p[i] != PhraseState::Reanchor;
        if (t0 >= 61.0 && t1 <= 99.0) inside &= p[i] == PhraseState::NoPulse;
        if (t0 >= 101.0) afterLocked &= p[i] == PhraseState::Locked;
    }
    CHECK(noBroken, "never Broken, no new grid (the tracker's jump to the off-beats is not one)");
    CHECK(inside, "the off-beat stretch reads as no pulse");
    CHECK(afterLocked, "the grid holds after it");
}

// Kick on 1 and 3, a hat on every beat, and a mid-range part that comes in
// for 8 bars and drops out for 8. A 2-beat pickup puts the bars on beat 2
// of the grid; counted from there the part changes on bars 3, 11, 19, ...
void testBarAndPhrasePhase() {
    g_context = "bar and phrase phase";
    const double bpm = 128.0, beat = 60.0 / bpm, first = 0.05, seconds = 180.0;
    const size_t frames = static_cast<size_t>(seconds * kRate);
    std::vector<float> mono(frames);
    Rng rng{ 77 };
    for (auto &v : mono) v = static_cast<float>(0.005 * rng.next());
    auto add = [&](double at, double length, auto sample) {
        const auto start = static_cast<size_t>(at * kRate);
        for (size_t i = 0; i < static_cast<size_t>(length * kRate) && start + i < frames; i++) {
            mono[start + i] += static_cast<float>(sample(static_cast<double>(i) / kRate));
        }
    };
    std::int64_t beats = 0;
    for (std::int64_t j = 0; first + j * beat < seconds - 0.2; j++, beats++) {
        const double t = first + j * beat;
        add(t, 0.06, [&](double s) { return 0.3 * std::exp(-s / 0.01) * rng.next(); });                         // hat
        if (j % 2 == 0) add(t, 0.4, [&](double s) { return 0.7 * std::exp(-s / 0.12) * std::sin(2 * kPi * 60 * s); });  // kick
    }
    // The part: bars k = 3..10, 19..26, ... (bar k starts on beat 2 + 4k)
    for (std::int64_t k = 3; 2 + 4 * (k + 1) <= beats; k++) {
        if (((k - 3) / 8) % 2 != 0) continue;
        const double t = first + (2 + 4 * k) * beat;
        add(t, 4 * beat, [&](double s) { return 0.15 * std::sin(2 * kPi * 1000 * s); });
    }

    OnsetEnvelope env(kRate);
    for (size_t pos = 0; pos < mono.size(); pos += 4096) env.addInterleaved(mono.data() + pos, std::min<size_t>(4096, mono.size() - pos), 1);
    const BeatGrid g = analyseBeatGrid(env.values(), env.bands(), env.framesPerSecond(), env.firstFrameSeconds(), seconds);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    printf("    bar phase %d (confidence %.2f), phrase phase %d (confidence %.2f)\n", g.barPhase, g.barConfidence,
           g.phrasePhaseBars, g.phraseConfidence);
    CHECK(std::fabs(g.bpm - bpm) <= 0.01, "BPM within 0.01");
    CHECK_EQ(g.barPhase, 2, "bars start on beat 2");
    CHECK(g.barConfidence > kMinPhraseConfidence, "bar phase confidence over 0.15");
    CHECK_EQ(g.phrasePhaseBars, 3, "phrases start on bar 3");
    CHECK(g.phraseConfidence > kMinPhraseConfidence, "phrase phase confidence over 0.15");
    CHECK_EQ(g.firstBarBeat(), 2, "bar statistics start on the bar phase");
    CHECK(!g.bars.empty() && g.bars[1].matched == 4, "a bar holds its four beats");
}

// --- Network source ----------------------------------------------------------

BeatGrid analyseWithNetwork(const Track &t, const RawBeats &network) {
    const std::vector<float> audio = render(t);
    OnsetEnvelope env(kRate);
    for (size_t pos = 0; pos < audio.size(); pos += 4096) {
        env.addInterleaved(audio.data() + pos, std::min<size_t>(4096, audio.size() - pos), 1);
    }
    return analyseNetworkBeatGrid(network, env.values(), env.bands(), env.framesPerSecond(), env.firstFrameSeconds(), t.seconds);
}

// The network places beats where they are but its timing shifts by section
// (+15 ms, then -12 ms); in a beatless intro it places beats it is unsure
// of. The grid lands on the onsets, the intro reads no pulse, the downbeats
// set the bars.
void testNetworkGrid() {
    g_context = "network grid";
    const double bpm = 128.0, beat = 60.0 / bpm;
    Track t;
    RawBeats net;
    Rng rng{ 99 };
    for (std::int64_t j = 0; 0.05 + j * beat < t.seconds - 0.2; j++) {
        const double c = 0.05 + j * beat;
        if (c < 30.0) {   // intro: texture, no clicks; unsure beats a little off
            net.beats.push_back(c + 0.040);
            net.confidence.push_back(0.6f);
            continue;
        }
        t.clicks.push_back(c);
        net.beats.push_back(c + (c < 90.0 ? 0.015 : -0.012) + 0.003 * rng.next());
        net.confidence.push_back(0.99f);
        if (j % 4 == 1) net.downbeats.push_back(net.beats.back());
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    CHECK(g.source == BeatSource::BeatThis, "source recorded");
    CHECK(std::fabs(g.bpm - bpm) <= 0.01, "BPM within 0.01");
    double worst = 0.0;
    for (double e : phaseErrors(g, t.clicks)) worst = std::max(worst, std::fabs(e));
    printf("    network grid: worst phase error %.2f ms (network off by +15 / -12 ms)\n", worst * 1000.0);
    CHECK(worst < 0.002, "on the onsets within 2 ms, not on the network's timing");
    CHECK_EQ(g.barPhase, 1, "bars from the downbeats");
    CHECK(g.barConfidence > 0.99f, "every downbeat agrees");
    const std::vector<PhraseState> p = phrases(g, 4);
    printPhrases(p);
    const double phraseLength = 16 * beat, barsFrom = g.beatTime(g.firstBarBeat());
    bool intro = true, rest = true;
    for (size_t i = 0; i < p.size(); i++) {
        const double t0 = barsFrom + i * phraseLength, t1 = t0 + phraseLength;
        if (t1 <= 30.0) intro &= p[i] == PhraseState::NoPulse;
        if (t0 >= 30.5 && t1 <= t.seconds - 1.0) rest &= p[i] == PhraseState::Locked;
    }
    CHECK(intro, "unsure beats in the intro: no pulse");
    CHECK(rest, "Locked where the clicks are");
    CHECK(g.tempoStrength > 0.7f && g.tempoStrength < 0.9f, "strength: the share of beats heard on the grid (150 of 180 s)");
    CHECK(!g.uncertain, "certain");
    const TempoResult tag = networkTempo(g);
    CHECK(tag.valid && tag.bpm == g.bpm && tag.strength == g.tempoStrength, "tag tempo: the network grid's");
}

// Where the kick is out the network follows a line a 16th late: still on
// the grid's subdivisions, so no pulse rather than broken, and no new grid
void testNetworkSubdivisions() {
    g_context = "network 16ths";
    const double bpm = 128.0, beat = 60.0 / bpm;
    Track t;
    RawBeats net;
    for (std::int64_t j = 0; 0.05 + j * beat < t.seconds - 0.2; j++) {
        double c = 0.05 + j * beat;
        if (c >= 60.0 && c < 100.0) c += beat / 4;
        t.clicks.push_back(c);
        net.beats.push_back(c);
        net.confidence.push_back(0.99f);
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    const std::vector<PhraseState> p = phrases(g, 4);
    printPhrases(p);
    const double phraseLength = 16 * beat, barsFrom = g.beatTime(g.firstBarBeat());
    bool noBroken = true, inside = true;
    for (size_t i = 0; i < p.size(); i++) {
        const double t0 = barsFrom + i * phraseLength, t1 = t0 + phraseLength;
        noBroken &= p[i] != PhraseState::Broken && p[i] != PhraseState::Reanchor;
        if (t0 >= 61.0 && t1 <= 99.0) inside &= p[i] == PhraseState::NoPulse;
    }
    CHECK(noBroken, "never Broken, no new grid");
    CHECK(inside, "the 16th stretch reads as no pulse");
}

// The kick out under a rolling 16th bassline (its notes 30 ms behind the
// grid's 16ths), as in Astral Projection - Another World: the network first
// ticks every 16th unsure (a region at four times the tempo), then wanders
// between the 16ths at 0.85. Neither a new grid nor broken: no pulse.
void testNetworkKickOut() {
    g_context = "network kick out";
    const double bpm = 138.0, beat = 60.0 / bpm;
    Track t;
    RawBeats net;
    for (std::int64_t j = 0; 0.05 + j * beat < t.seconds - 0.2; j++) {
        const double c = 0.05 + j * beat;
        if (c >= 60.0 && c < 100.0) {
            for (int s = 0; s < 4; s++) t.clicks.push_back(c + s * beat / 4 + 0.030);
            if (c < 75.0) {
                for (int s = 0; s < 4; s++) {
                    net.beats.push_back(c + s * beat / 4 + 0.030);
                    net.confidence.push_back(0.6f);
                }
            } else {
                net.beats.push_back(c - 0.37 * beat);
                net.confidence.push_back(0.85f);
            }
            continue;
        }
        t.clicks.push_back(c);
        net.beats.push_back(c);
        net.confidence.push_back(0.99f);
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    CHECK(std::fabs(g.bpm - bpm) <= 0.01, "BPM within 0.01");
    bool fourTimes = false, unsureFlagged = true;
    for (const BeatRegion &r : g.regions) {
        if (r.beatCount < kMinStableBeats || std::fabs(r.beatSeconds - beat / 4) > 0.002) continue;
        fourTimes = true;
        unsureFlagged &= r.unsure;
    }
    CHECK(fourTimes, "the unsure 16ths form a region at four times the tempo");
    CHECK(unsureFlagged, "which is flagged unsure");
    const std::vector<PhraseState> p = phrases(g, 4);
    printPhrases(p);
    const double phraseLength = 16 * beat, barsFrom = g.beatTime(g.firstBarBeat());
    bool clean = true, inside = true, outside = true;
    for (size_t i = 0; i < p.size(); i++) {
        const double t0 = barsFrom + i * phraseLength, t1 = t0 + phraseLength;
        clean &= p[i] != PhraseState::Broken && p[i] != PhraseState::Reanchor;
        if (t0 >= 60.5 && t1 <= 99.5) inside &= p[i] == PhraseState::NoPulse;
        if ((t1 <= 59.5 || t0 >= 100.5) && t1 <= t.seconds - 1.0) outside &= p[i] == PhraseState::Locked;
    }
    CHECK(clean, "never Broken, no new grid");
    CHECK(inside, "the kickless stretch reads as no pulse");
    CHECK(outside, "Locked where the kick plays");
}

// Off the grid, a network that is sure of its beats still counts: the
// music itself 0.37 beat off for 40 s
void testNetworkSureOffGrid() {
    g_context = "network sure off grid";
    const double bpm = 138.0, beat = 60.0 / bpm;
    Track t;
    RawBeats net;
    for (std::int64_t j = 0; 0.05 + j * beat < t.seconds - 0.2; j++) {
        double c = 0.05 + j * beat;
        if (c >= 60.0 && c < 100.0) c -= 0.37 * beat;
        t.clicks.push_back(c);
        net.beats.push_back(c);
        net.confidence.push_back(0.99f);
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    const std::vector<PhraseState> p = phrases(g, 4);
    printPhrases(p);
    const double phraseLength = 16 * beat, barsFrom = g.beatTime(g.firstBarBeat());
    bool flagged = true;
    for (size_t i = 0; i < p.size(); i++) {
        const double t0 = barsFrom + i * phraseLength, t1 = t0 + phraseLength;
        if (t0 >= 60.5 && t1 <= 99.5) flagged &= p[i] == PhraseState::Broken || p[i] == PhraseState::Reanchor;
    }
    CHECK(flagged, "the shifted stretch reads as Broken or a new grid, not no pulse");
}

// A tempo change mid-track (an analogue sequencer restarted at another
// speed): the master grid holds one tempo and the other half is Broken on
// it; its section has its own tempo and is Locked on it
void testSectionsTempoChange() {
    g_context = "sections, tempo change";
    Track t;
    RawBeats net;
    const double change = 90.0;
    std::int64_t j = 0;
    for (double c = 0.05; c < t.seconds - 0.2; c += 60.0 / (c < change ? 126.0 : 140.0), j++) {
        t.clicks.push_back(c);
        net.beats.push_back(c);
        net.confidence.push_back(0.99f);
        if (j % 4 == 0) net.downbeats.push_back(c);
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    const std::vector<PhraseState> master = phrases(g);
    printPhrases(master);
    // (No pulse rather than Broken there: beats at another tempo land on the
    // master grid's subdivisions often enough to read as off-beat bars)
    size_t offMaster = 0;
    for (PhraseState s : master) offMaster += s != PhraseState::Locked;
    CHECK(offMaster > 4, "the master grid holds one tempo: the other half is not Locked on it");

    CHECK_EQ(g.sections.size(), 2, "two sections");
    if (g.sections.size() != 2) return;
    const GridSection &a = g.sections[0], &b = g.sections[1];
    printf("    sections: %.3f BPM from %.2f s, %.3f BPM from %.2f s\n", a.bpm, a.startSeconds, b.bpm, b.startSeconds);
    CHECK(std::fabs(a.bpm - 126.0) <= 0.01, "first section 126 BPM");
    CHECK(std::fabs(b.bpm - 140.0) <= 0.01, "second section 140 BPM");
    // The last click on the old tempo is on both grids; the new one starts a beat later
    CHECK(b.startSeconds >= change && b.startSeconds <= change + 2 * 60.0 / 126.0, "the second starts at the change");
    CHECK(worstSectionError(a, t.clicks, 0.0, b.startSeconds - kBeatTolerance) < 0.005, "clicks before the change on the first grid");
    CHECK(worstSectionError(b, t.clicks, b.startSeconds, t.seconds) < 0.005, "clicks after it on the second");
    CHECK(a.barPhase == 0 && b.barPhase >= 0, "bars from each section's downbeats");
    const std::vector<PhraseState> pa = sectionPhrases(a, g.source), pb = sectionPhrases(b, g.source);
    printPhrases(pa);
    printPhrases(pb);
    CHECK_EQ(unlockedBeforeLast(pa), 0, "first section Locked");
    CHECK_EQ(unlockedBeforeLast(pb), 0, "second section Locked");
}

// The network counting double time for a stretch (double-time hats) on the
// same beats: the same grid at another level, not a new one
void testNetworkDoubleTime() {
    g_context = "network double time";
    const double bpm = 128.0, beat = 60.0 / bpm;
    Track t;
    RawBeats net;
    for (std::int64_t j = 0; 0.05 + j * beat < t.seconds - 0.2; j++) {
        const double c = 0.05 + j * beat;
        t.clicks.push_back(c);
        net.beats.push_back(c);
        net.confidence.push_back(0.99f);
        if (j % 4 == 0) net.downbeats.push_back(c);
        if (c >= 70.0 && c < 110.0) {   // and every half beat there
            t.clicks.push_back(c + 0.5 * beat);
            net.beats.push_back(c + 0.5 * beat);
            net.confidence.push_back(0.99f);
        }
    }
    const BeatGrid g = analyseWithNetwork(t, net);
    CHECK(g.valid, "valid grid");
    if (!g.valid) return;
    CHECK(std::fabs(g.bpm - bpm) <= 0.01, "the master grid at the beat level");
    size_t doubled = 0;
    for (const BeatRegion &r : g.regions) doubled += r.stable() && std::fabs(60.0 / r.beatSeconds - 2 * bpm) < 1.0;
    CHECK(doubled >= 1, "a stable region at double tempo");
    bool flagged = false;
    for (const BarStat &b : g.bars) flagged |= (b.flags & kBarRegionStart) != 0;
    CHECK(!flagged, "no new grid at the switches");
    CHECK(g.sections.empty(), "one grid throughout: no sections");
    printPhrases(phrases(g));
}

void testInvalid() {
    g_context = "invalid";
    const BandEnergies none;
    CHECK(!analyseBeatGrid({}, none, 172.0, 0.0, 0.0).valid, "no envelope");
    CHECK(!analyseBeatGrid(std::vector<float>(2000, 0.0f), none, 172.0, 0.0, 11.6).valid, "silence");
    CHECK(classifyPhrase(nullptr, 0, static_cast<uint8_t>(BeatSource::Classic)) == PhraseState::NoPulse, "no bars");
}

// Hour-long mixes have ~8000 beats; the region search must stay fast
void testRegionSpeed() {
    g_context = "region speed";
    Rng rng{ 7 };
    std::vector<double> beats;
    double t = 0.0, phase = 0.0;
    for (size_t i = 0; i < 8000; i++) {
        if (i % 1500 == 1499) phase += 0.05;   // an edit every ~12 min
        beats.push_back(t + phase + 0.008 * rng.next());
        t += 60.0 / 128.0;
    }
    const auto started = std::chrono::steady_clock::now();
    const auto regions = detail::constantRegions(beats);
    const double seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
    printf("    8000 beats: %zu regions in %.3f s\n", regions.size(), seconds);
    CHECK(seconds < 2.0, "under 2 s, instrumented");
    CHECK(detail::masterGrid(regions, beats).valid, "a master grid");
}

} // namespace

int main() {
    testBands();
    testConstantRegions();
    testSnap();
    testHints();
    testClickTracks();
    testJitter();
    testPhaseJump();
    testRamp();
    testSilence();
    testBarAndPhrasePhase();
    testOffbeatSection();
    testNetworkGrid();
    testNetworkSubdivisions();
    testNetworkKickOut();
    testNetworkSureOffGrid();
    testSectionsTempoChange();
    testNetworkDoubleTime();
    testInvalid();
    testRegionSpeed();
    TEST_MAIN_END();
}
