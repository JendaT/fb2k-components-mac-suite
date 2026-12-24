//
//  GridTypes.h
//  foo_jl_bpm_mac
//
//  The values a beat grid is stored and served as, and the rule for how a
//  phrase is drawn. Same layouts, numbers and rule as the public
//  shared/jl_beatgrid_types.h, which core can't include: a change belongs in
//  both, and Tests/BeatGridApiTests.cpp fails if they part.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

// A stretch of detected beats that fits one straight grid
struct GridRegion {
    double start_seconds;       // first beat
    double beat_seconds;
    uint32_t beat_count;        // intervals
    uint32_t flags;             // kRegion*
};
constexpr uint32_t kRegionQuiet = 1;        // most beats without pulse (a silence the tracker ran through)

// One bar (4 beats) of the master grid
struct BarStat {
    int8_t offset_ms;           // median signed offset of the detected beats from their grid beats, clamped
    uint8_t matched;            // grid beats with a detected beat within 25 ms, 0..4
    uint8_t pulse;              // how much beat the bar has, kPulseUnit the norm
    uint8_t flags;              // kBar*
};
// A stable region with another phase or tempo than the one before it begins
// in this bar, its first beat off that region's grid (an edit, a re-recorded
// section) or its tempo stepping by more than kTempoStep
constexpr uint8_t kBarRegionStart = 1;
// The bar's onsets fall between the beats, or a network's beats only on the
// grid's quarter / half beats: nothing on the beats to judge the grid by
constexpr uint8_t kBarOffbeat = 2;
// Classic grids: the track's median bar. Network grids: a quarter of it for
// each beat that counts, 0 under two such beats.
constexpr int kPulseUnit = 64;

enum class BeatSource : uint8_t { Classic = 0, BeatThis = 1 };

struct GridSummary {
    double bpm;
    double anchor_seconds;      // master-grid beat 0: the first grid beat at or after 0
    float tempo_strength;       // 0..1
    int8_t bar_phase;           // beat index mod 4 that starts a bar; -1 unknown
    int8_t phrase_phase_bars;   // bar index mod 8 that starts a 32-beat phrase; -1 unknown
    uint8_t reserved0[2];
    float phrase_confidence;    // 0..1; under kMinPhraseConfidence don't claim phrase starts
    uint8_t source;             // BeatSource
    uint8_t reserved1[3];
};
constexpr float kMinPhraseConfidence = 0.15f;

// A stretch of the track on one straight grid; its bars are bar_count of the
// sections' common bar array, from first_bar
struct SectionRecord {
    double start_seconds;       // 0 for the first; else the first beat of the new grid
    double bpm;
    double anchor_seconds;      // its beat 0: the first grid beat from start_seconds (within 25 ms before it)
    int8_t bar_phase;
    int8_t phrase_phase_bars;
    uint8_t reserved0[2];
    float phrase_confidence;
    uint32_t first_bar;
    uint32_t bar_count;
};

static_assert(sizeof(GridRegion) == 24 && sizeof(BarStat) == 4 && sizeof(GridSummary) == 32 && sizeof(SectionRecord) == 40);

// The master grid as the single section of a track on one grid throughout
inline SectionRecord masterSection(const GridSummary &grid, size_t barCount) {
    SectionRecord s{};
    s.start_seconds = 0.0;
    s.bpm = grid.bpm;
    s.anchor_seconds = grid.anchor_seconds;
    s.bar_phase = grid.bar_phase;
    s.phrase_phase_bars = grid.phrase_phase_bars;
    s.phrase_confidence = grid.phrase_confidence;
    s.first_bar = 0;
    s.bar_count = static_cast<uint32_t>(barCount);
    return s;
}

enum class PhraseState : uint8_t {
    Locked,                     // on the grid
    Drifting,                   // off by 10-25 ms, or 40-75% of the beats heard matched
    Broken,                     // off by more, or fewer matched, with pulse present
    NoPulse,                    // a beatless stretch: never counted as broken
    Reanchor,                   // a new grid starts in the phrase
};
constexpr double kLockedMs = 10.0;
constexpr double kDriftingMs = 25.0;
constexpr double kLockedShare = 0.75;
constexpr double kBrokenShare = 0.40;
constexpr double kNoPulseLevel = 0.25;      // of kPulseUnit

// The beats of a bar that say something about the grid, matched or not: all
// four of a classic grid, only the ones a network heard of its grid. A beat
// the music leaves out is not a miss.
inline size_t heardBeats(const BarStat &bar, uint8_t source) {
    if (source != static_cast<uint8_t>(BeatSource::BeatThis)) return 4;
    const size_t counted = static_cast<size_t>(bar.pulse) / (kPulseUnit / 4);
    return std::min<size_t>(4, std::max<size_t>(counted, bar.matched));
}

// The state of the phrase made of `count` bars (4 for 16 beats, 8 for 32) of
// a grid from `source`. Re-anchor wins, then no pulse (most bars under a
// quarter of the median or off-beat only), then the median absolute offset
// and the share of the beats heard that matched, over the other bars, decide.
inline PhraseState classifyPhrase(const BarStat *bars, size_t count, uint8_t source) {
    if (!bars || count == 0) return PhraseState::NoPulse;
    size_t quiet = 0, matched = 0, heard = 0;
    bool regionStart = false;
    std::vector<double> offsets;
    offsets.reserve(count);
    for (size_t i = 0; i < count; i++) {
        regionStart |= (bars[i].flags & kBarRegionStart) != 0;
        if (bars[i].pulse < kNoPulseLevel * kPulseUnit || (bars[i].flags & kBarOffbeat)) {
            quiet++;
            continue;
        }
        matched += bars[i].matched;
        heard += heardBeats(bars[i], source);
        offsets.push_back(std::fabs(static_cast<double>(bars[i].offset_ms)));
    }
    if (regionStart) return PhraseState::Reanchor;
    if (quiet * 2 > count || offsets.empty()) return PhraseState::NoPulse;

    const size_t mid = offsets.size() / 2;
    std::nth_element(offsets.begin(), offsets.begin() + static_cast<std::ptrdiff_t>(mid), offsets.end());
    double offset = offsets[mid];
    if (offsets.size() % 2 == 0) {
        offset = 0.5 * (offset + *std::max_element(offsets.begin(), offsets.begin() + static_cast<std::ptrdiff_t>(mid)));
    }
    const double share = heard > 0 ? static_cast<double>(matched) / static_cast<double>(heard) : 0.0;
    if (offset > kDriftingMs || share < kBrokenShare) return PhraseState::Broken;
    if (offset > kLockedMs || share < kLockedShare) return PhraseState::Drifting;
    return PhraseState::Locked;
}

JL_COMPONENT_END
