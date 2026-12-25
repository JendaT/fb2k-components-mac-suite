//
//  BeatJump.h
//  foo_wave_seekbar_mac
//
//  Beat jumps, beat loops and seeking to a beat, on a track's list of beats:
//  jumps that keep the position's place within its beat, the beat nearest a
//  click, loops from the beat behind the cursor, and what a playing loop asks
//  of playback at each position check. Header-only; MixerController keeps the
//  state and seeks.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <limits>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// The grid that holds at a place of the track: its tempo and beat 0
struct GridAt {
    double bpm = 0.0;
    double anchorSeconds = 0.0;
};

// Nothing is placed closer than this to the track's end: seeking there
// skips to the next track
constexpr double kBeatEndMargin = 0.25;
// A beat this little ahead of the cursor counts as behind it: the loop was
// asked for on the beat, a hair early
constexpr double kLoopSnapAhead = 0.03;
// Playback this far past a loop's end was moved there (a click, a jump, a
// seek from elsewhere), not carried by playing: it plays on, the loop waits
constexpr double kLoopSlack = 0.5;

// `seconds` as a beat number: i at beats[i], fractional between beats;
// before the first beat and after the last the nearest interval carries
// on. NAN with fewer than two beats.
inline double beatPosition(const std::vector<double> &beats, double seconds) {
    const size_t n = beats.size();
    if (n < 2 || !std::isfinite(seconds)) return NAN;
    const size_t above = static_cast<size_t>(std::upper_bound(beats.begin(), beats.end(), seconds) - beats.begin());
    const size_t lo = above == 0 ? 0 : std::min(above - 1, n - 2);
    return static_cast<double>(lo) + (seconds - beats[lo]) / (beats[lo + 1] - beats[lo]);
}

// The time of beat number `position` (beatPosition's inverse)
inline double timeAtBeat(const std::vector<double> &beats, double position) {
    const size_t n = beats.size();
    if (n < 2 || !std::isfinite(position)) return NAN;
    const double floor = std::floor(position);
    const size_t lo = floor <= 0.0 ? 0 : std::min(static_cast<size_t>(floor), n - 2);
    return beats[lo] + (position - static_cast<double>(lo)) * (beats[lo + 1] - beats[lo]);
}

// The beat nearest `seconds`; NAN without beats
inline double nearestBeat(const std::vector<double> &beats, double seconds) {
    if (beats.empty() || !std::isfinite(seconds)) return NAN;
    const auto above = std::lower_bound(beats.begin(), beats.end(), seconds);
    if (above == beats.begin()) return beats.front();
    if (above == beats.end()) return beats.back();
    return seconds - *(above - 1) <= *above - seconds ? *(above - 1) : *above;
}

// `seconds` moved by `count` beats, at the same place within its beat.
// Back past the start stops at 0; NAN when it would land too near the end
// (or there is no grid).
inline double jumpTarget(const std::vector<double> &beats, double seconds, int count, double duration) {
    const double t = timeAtBeat(beats, beatPosition(beats, seconds) + count);
    if (std::isnan(t) || t > duration - kBeatEndMargin) return NAN;
    return std::max(0.0, t);
}

// The place nearest `to` at the same place within its beat as `now`: the
// place within the beat on the grid of `now` (beat length and a beat's
// time), the landing on the grid that holds at `to`. Within half a beat of
// `to`. The loop DSP lands the same way (LoopEngine::targetOf); a seek in
// its place uses this. NAN without a grid.
inline double inPhaseLanding(double now, double beat, double anchor, double to, double toBeat, double toAnchor) {
    if (!(beat > 0.0) || !(toBeat > 0.0) || !std::isfinite(now) || !std::isfinite(to) || !std::isfinite(anchor) ||
        !std::isfinite(toAnchor)) {
        return NAN;
    }
    const double x = (now - anchor) / beat;
    const double phase = x - std::floor(x);
    return toAnchor + (std::round((to - toAnchor) / toBeat - phase) + phase) * toBeat;
}

// A loop over whole beats
struct BeatLoop {
    double start = 0.0;
    double end = 0.0;
    int64_t firstBeat = 0;      // index into the beats
    int beats = 0;              // its length; 0 = no loop

    bool active() const { return beats > 0 && end > start; }
    double length() const { return end - start; }
    bool contains(double seconds) const { return active() && seconds >= start && seconds < end; }
};

// `length` beats from beat `first`; no loop when that starts before the
// track or ends too near its end
inline BeatLoop loopFromBeat(const std::vector<double> &beats, int64_t first, int length, double duration) {
    BeatLoop loop;
    if (beats.size() < 2 || length <= 0 || first < 0) return loop;
    const double start = timeAtBeat(beats, static_cast<double>(first));
    const double end = timeAtBeat(beats, static_cast<double>(first + length));
    if (std::isnan(start) || std::isnan(end) || start < 0.0 || end > duration - kBeatEndMargin || !(end > start)) {
        return loop;
    }
    loop.start = start;
    loop.end = end;
    loop.firstBeat = first;
    loop.beats = length;
    return loop;
}

// How far from a phrase start a loop's start is caught by it, in beats:
// a loop asked for up to this many beats after the phrase start (late) ...
inline int phraseCatchBehind(int length) { return length >= 16 ? 4 : length >= 8 ? 2 : 1; }
// ... or up to a beat before it (early)
constexpr int kPhraseCatchAhead = 1;

// `length` beats from the beat at or behind `seconds` (one kLoopSnapAhead
// ahead counts as behind; before the first beat, from the first). Near a
// phrase start (`phraseStarts`, seconds, the 16-beat marks) the loop starts
// there instead: a beat or two late, or one early, the intention was the
// phrase, the more so the longer the loop.
inline BeatLoop makeLoop(const std::vector<double> &beats, double seconds, int length, double duration,
                         const std::vector<double> &phraseStarts = {}) {
    if (beats.size() < 2 || !std::isfinite(seconds)) return {};
    const auto above = std::upper_bound(beats.begin(), beats.end(), seconds + kLoopSnapAhead);
    int64_t first = above == beats.begin() ? 0 : static_cast<int64_t>(above - beats.begin()) - 1;
    int64_t best = first;
    int64_t bestDistance = std::numeric_limits<int64_t>::max();
    for (double p : phraseStarts) {
        const int64_t phrase = static_cast<int64_t>(std::llround(beatPosition(beats, p)));
        const int64_t d = phrase - first;   // positive: the phrase starts after the beat behind the cursor
        if (d < -phraseCatchBehind(length) || d > kPhraseCatchAhead || phrase < 0) continue;
        if (std::abs(d) < bestDistance) {
            bestDistance = std::abs(d);
            best = phrase;
        }
    }
    first = best;
    return loopFromBeat(beats, first, length, duration);
}

// The same start, `length` beats long
inline BeatLoop resizedLoop(const std::vector<double> &beats, const BeatLoop &loop, int length, double duration) {
    return loop.active() ? loopFromBeat(beats, loop.firstBeat, length, duration) : BeatLoop{};
}

// The loop moved by `count` beats; no loop when that leaves the track
inline BeatLoop movedLoop(const std::vector<double> &beats, const BeatLoop &loop, int count, double duration) {
    return loop.active() ? loopFromBeat(beats, loop.firstBeat + count, loop.beats, duration) : BeatLoop{};
}

// Where `seconds` lands with the loop repeating: its distance from the
// loop's start, modulo the length
inline double wrappedIntoLoop(const BeatLoop &loop, double seconds) {
    if (!loop.active()) return seconds;
    const double into = std::fmod(seconds - loop.start, loop.length());
    return loop.start + (into < 0.0 ? into + loop.length() : into);
}

// What a loop asks of playback at position `seconds`, checked again in
// about `lookahead` seconds. The loop stays set until it is switched off:
// it only acts on playback that was inside it at the last check (`wasInside`)
// and has run on to its end; before it, playback runs into it; moved past it,
// playback plays on.
struct LoopStep {
    enum Kind { None, Seek, Schedule };
    Kind kind = None;
    double value = 0.0;         // Seek: where to; Schedule: how long until the end
};

inline LoopStep loopStep(const BeatLoop &loop, double seconds, double lookahead, bool wasInside) {
    if (!loop.active() || !std::isfinite(seconds) || !wasInside) return {};
    if (seconds < loop.start || seconds > loop.end + kLoopSlack) return {};   // moved elsewhere
    // Late: back to the start, as far in as it overran, so the beat holds
    if (seconds >= loop.end) return { LoopStep::Seek, loop.start + std::fmod(seconds - loop.end, loop.length()) };
    if (loop.end - seconds <= lookahead) return { LoopStep::Schedule, loop.end - seconds };
    return {};
}

JL_COMPONENT_END
