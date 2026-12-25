#pragma once

//
// BeatGridTypes.h — beat grid values shared by BPM Analyzer (the
// provider) and the components that draw them (Waveform Seekbar), plus the
// phrase-marker rules, so every consumer colours a phrase the same way.
//
// No foobar2000 SDK. shared/jl_beatgrid_types.h gives all of it its global
// names again and shared/jl_beatgrid_api.h adds the service on top. All of
// it is inline: a component that isn't on the core yet has no core library
// to link.
//
// Grid model: one master grid per track, beat j at
// anchor_seconds + j * 60 / bpm. Bars of 4 beats start on beat bar_phase
// (beat 0 when bar_phase is -1, unknown): bar i covers beats
// jl_first_bar_beat() + 4i .. + 3, and so do the per-bar statistics, which
// say how well the detected beats sit on the grid. A phrase of 16 or 32
// beats aggregates 4 or 8 bars at draw time, starting on bar
// phrase_phase_bars (mod 8) when phrase_confidence allows.
//
// Sections: where the track leaves its master grid for another (a tempo
// change, an edit), a new grid is confirmed and the bar it starts in is
// flagged jl_bar_region_start. Drawing that follows those changes reads the
// grid as sections instead (jl_grid_section): the track cut at each new
// grid, every section with its own tempo, phase, bars, phrase count and bar
// statistics. A track on one grid throughout is a single section, the
// master grid.
//
// ABI: these structs cross the dylib boundary inside pfc::array_t (see
// shared/jl_beatgrid_api.h). Their layouts are FROZEN for the service GUID there:
// changing a field means a new GUID, so an older provider reads as missing
// instead of misbehaving. Reserved bytes are zero.
//

#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

JL_BEGIN
// A stretch of detected beats that fits one straight grid
struct jl_beat_region {
    double start_seconds;       // first beat
    double beat_seconds;
    std::uint32_t beat_count;        // intervals; under jl_beatgrid_min_stable_beats = unstable
    std::uint32_t flags;             // jl_region_*
};
enum : std::uint32_t {
    jl_region_quiet = 1,        // most beats without pulse (a silence the tracker ran through)
};
inline constexpr std::uint32_t jl_beatgrid_min_stable_beats = 16;

// One bar (4 beats) of the master grid
struct jl_bar_stat {
    std::int8_t offset_ms;           // median signed offset of the detected beats from their grid beats, clamped
    std::uint8_t matched;            // grid beats with a detected beat within 25 ms, 0..4
    std::uint8_t pulse;              // how much beat the bar has, jl_pulse_unit the norm (see below)
    std::uint8_t flags;              // jl_bar_*
};
enum : std::uint8_t {
    // A stable region with another phase or tempo than the one before it
    // begins in this bar (an edit, a re-recorded section, a tempo change)
    jl_bar_region_start = 1,
    // The bar's onsets fall between the beats (an off-beat bassline before
    // the kick comes in), or a Beat This! grid's beats sit only on the
    // grid's quarter / half beats (the kick out under a rolling bassline):
    // nothing on the beats to judge the grid by
    jl_bar_offbeat = 2,
};
// pulse: classic grids, the bar's mean onset energy with jl_pulse_unit the
// track's median bar; Beat This! grids, jl_pulse_unit / 4 for each beat that
// counts (the network sure of it, an onset confirming it; off its grid beat
// only when the network is very sure), 0 under two such beats
inline constexpr int jl_pulse_unit = 64;

enum jl_beatgrid_source : std::uint8_t {
    jl_beatgrid_source_classic = 0,     // onset envelope + dynamic programming
    jl_beatgrid_source_beat_this = 1,   // Beat This! network (JKU Linz), its beats moved to the onsets
};

struct jl_beatgrid_summary {
    double bpm;
    double anchor_seconds;      // master-grid beat 0: the first grid beat at or after 0
    float tempo_strength;       // 0..1 (Beat This!: share of grid beats heard on it); under jl_beatgrid_uncertain_strength draw neutral
    std::int8_t bar_phase;           // beat index mod 4 that starts a bar; -1 unknown
    std::int8_t phrase_phase_bars;   // bar index mod 8 that starts a 32-beat phrase; -1 unknown
    std::uint8_t reserved0[2];
    float phrase_confidence;    // 0..1; under jl_phrase_min_confidence don't claim phrase starts
    std::uint8_t source;             // jl_beatgrid_source
    std::uint8_t reserved1[3];
};
inline constexpr float jl_beatgrid_uncertain_strength = 0.3f;

// A stretch of the track on one straight grid, beat j at
// anchor_seconds + j * 60 / bpm. Its bars start on beat bar_phase (0 when
// unknown) and run to where the next section starts; bar i covers its beats
// jl_section_first_bar_beat() + 4i .. + 3, and so do its statistics,
// measured against its own grid: the sections' bar array from first_bar,
// bar_count of them. Phrases count from its own phrase phase.
struct jl_grid_section {
    double start_seconds;       // 0 for the first; else the first beat of the new grid
    double bpm;
    double anchor_seconds;      // its beat 0: the first grid beat from start_seconds (within 25 ms before it)
    std::int8_t bar_phase;           // beat index mod 4 that starts a bar; -1 unknown
    std::int8_t phrase_phase_bars;   // bar index mod 8 that starts a 32-beat phrase; -1 unknown
    std::uint8_t reserved0[2];
    float phrase_confidence;    // 0..1; under jl_phrase_min_confidence don't claim phrase starts
    std::uint32_t first_bar;
    std::uint32_t bar_count;
};
inline constexpr float jl_phrase_min_confidence = 0.15f;

static_assert(sizeof(jl_beat_region) == 24, "jl_beat_region layout is frozen");
static_assert(sizeof(jl_bar_stat) == 4, "jl_bar_stat layout is frozen");
static_assert(sizeof(jl_beatgrid_summary) == 32, "jl_beatgrid_summary layout is frozen");
static_assert(sizeof(jl_grid_section) == 40, "jl_grid_section layout is frozen");

inline double jl_beat_time(const jl_beatgrid_summary &grid, std::int64_t beat) {
    return grid.bpm > 0.0 ? grid.anchor_seconds + static_cast<double>(beat) * 60.0 / grid.bpm : 0.0;
}

// The beat bar 0 (and bars[0] of the statistics) starts on
inline std::int64_t jl_first_bar_beat(const jl_beatgrid_summary &grid) {
    return grid.bar_phase > 0 ? grid.bar_phase : 0;
}

inline double jl_section_beat_time(const jl_grid_section &section, std::int64_t beat) {
    return section.bpm > 0.0 ? section.anchor_seconds + static_cast<double>(beat) * 60.0 / section.bpm : 0.0;
}

inline std::int64_t jl_section_first_bar_beat(const jl_grid_section &section) {
    return section.bar_phase > 0 ? section.bar_phase : 0;
}

// The master grid as the single section of a track on one grid throughout
inline jl_grid_section jl_master_section(const jl_beatgrid_summary &grid, std::size_t bar_count) {
    jl_grid_section s{};
    s.start_seconds = 0.0;
    s.bpm = grid.bpm;
    s.anchor_seconds = grid.anchor_seconds;
    s.bar_phase = grid.bar_phase;
    s.phrase_phase_bars = grid.phrase_phase_bars;
    s.phrase_confidence = grid.phrase_confidence;
    s.first_bar = 0;
    s.bar_count = static_cast<std::uint32_t>(bar_count);
    return s;
}

// ---------------------------------------------------------------------------
// Phrase markers
// ---------------------------------------------------------------------------

// How a phrase marker is drawn
enum jl_phrase_state : std::uint8_t {
    jl_phrase_locked,           // on the grid
    jl_phrase_drifting,         // off by 10-25 ms, or 40-75% of the beats heard matched
    jl_phrase_broken,           // off by more, or fewer matched, with pulse present
    jl_phrase_no_pulse,         // a beatless stretch: never counted as broken
    jl_phrase_reanchor,         // a new grid starts in the phrase
};

// Starting defaults, to be tuned against a library
inline constexpr double jl_phrase_locked_ms = 10.0;
inline constexpr double jl_phrase_drifting_ms = 25.0;
inline constexpr double jl_phrase_locked_share = 0.75;
inline constexpr double jl_phrase_broken_share = 0.40;
inline constexpr double jl_phrase_no_pulse_level = 0.25;   // of jl_pulse_unit

// The beats of a bar that say something about the grid, matched or not.
// A classic grid looks for an onset at every grid beat; a Beat This! grid
// counts only the beats it heard (its pulse): a grid beat the music leaves
// out, as a sparse build-up or a half-time breakdown does, is not a miss.
inline std::size_t jl_bar_heard_beats(const jl_bar_stat &bar, std::uint8_t source) {
    if (source != jl_beatgrid_source_beat_this) return 4;
    const std::size_t counted = static_cast<std::size_t>(bar.pulse) / (jl_pulse_unit / 4);
    return std::min<std::size_t>(4, std::max<std::size_t>(counted, bar.matched));
}

// The state of the phrase made of `count` bars (4 for 16 beats, 8 for 32)
// of a grid from `source`. Re-anchor wins, then no pulse (most bars under a
// quarter of the median or off-beat only), then the median absolute offset
// and the share of the beats heard that matched, over the other bars,
// decide: those bars say nothing about the grid.
inline jl_phrase_state jl_classify_phrase(const jl_bar_stat *bars, std::size_t count, std::uint8_t source) {
    if (!bars || count == 0) return jl_phrase_no_pulse;
    std::size_t quiet = 0, matched = 0, heard = 0;
    bool region_start = false;
    std::vector<double> offsets;
    offsets.reserve(count);
    for (std::size_t i = 0; i < count; i++) {
        region_start |= (bars[i].flags & jl_bar_region_start) != 0;
        if (bars[i].pulse < jl_phrase_no_pulse_level * jl_pulse_unit || (bars[i].flags & jl_bar_offbeat)) {
            quiet++;
            continue;
        }
        matched += bars[i].matched;
        heard += jl_bar_heard_beats(bars[i], source);
        offsets.push_back(std::fabs(static_cast<double>(bars[i].offset_ms)));
    }
    if (region_start) return jl_phrase_reanchor;
    if (quiet * 2 > count || offsets.empty()) return jl_phrase_no_pulse;

    const std::size_t mid = offsets.size() / 2;
    std::nth_element(offsets.begin(), offsets.begin() + static_cast<std::ptrdiff_t>(mid), offsets.end());
    double offset = offsets[mid];
    if (offsets.size() % 2 == 0) {
        offset = 0.5 * (offset + *std::max_element(offsets.begin(), offsets.begin() + static_cast<std::ptrdiff_t>(mid)));
    }
    const double share = heard > 0 ? static_cast<double>(matched) / static_cast<double>(heard) : 0.0;
    if (offset > jl_phrase_drifting_ms || share < jl_phrase_broken_share) return jl_phrase_broken;
    if (offset > jl_phrase_locked_ms || share < jl_phrase_locked_share) return jl_phrase_drifting;
    return jl_phrase_locked;
}
JL_END
