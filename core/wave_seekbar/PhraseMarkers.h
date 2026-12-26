//
//  PhraseMarkers.h
//  foo_wave_seekbar_mac
//
//  Phrase markers from a beat grid served by BPM Analyzer (jl_beatgrid):
//  where each 16- or 32-beat phrase starts, its state by the shared rule
//  (jl_classify_phrase), and how far to thin them so markers stay apart.
//  On the master grid, or following the grid where it changes: section by
//  section, each counting its own phrases on its own tempo. Also the
//  trusted grid for beats, jumps and loops: sections that don't fit their
//  own bars, or run at a multiple of the master's tempo, give way to the
//  master grid; and the phrase starts a loop catches on it.
//  Header-only, tested standalone; the view only draws what this returns.
//

#pragma once

#include "common/BeatGridTypes.h"
#include "common/Numbers.h"
#include "wave_seekbar/BeatJump.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>
#include <limits>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// A track's grid as fetched from the provider
struct PhraseGrid {
    jl_beatgrid_summary summary{};
    std::vector<jl_beat_region> regions;
    std::vector<jl_bar_stat> bars;
    // Section by section (get_sections); one section, or none fetched, when
    // the master grid holds throughout
    std::vector<jl_grid_section> sections;
    std::vector<jl_bar_stat> sectionBars;

    bool hasSections() const { return sections.size() > 1; }
};

// Markers closer than this double the phrase length (32 -> 64 -> 128 ...)
constexpr double kMinPhraseSpacing = 6.0;
constexpr int kMaxPhraseBeats = 1024;

// The phrase length to draw: `phraseBeats` (16 or 32), doubled while
// neighbouring markers would be under kMinPhraseSpacing points apart in a
// waveform `widthPoints` wide showing 1 / zoom of the track
inline int thinnedPhraseBeats(int phraseBeats, double bpm, double durationSeconds, double widthPoints,
                              double zoom = 1.0) {
    if (!(bpm > 0.0) || !(durationSeconds > 0.0) || !(widthPoints > 0.0) || phraseBeats <= 0) return phraseBeats;
    const double pointsPerBeat = 60.0 / bpm / durationSeconds * widthPoints * std::max(1.0, zoom);
    int beats = phraseBeats;
    while (beats < kMaxPhraseBeats && beats * pointsPerBeat < kMinPhraseSpacing) beats *= 2;
    return beats;
}

// The tempo that sets the thinning: the fastest section's when following
// the sections, so markers stay apart in all of them
inline double densestBpm(const PhraseGrid &grid, bool follow) {
    double bpm = grid.summary.bpm;
    if (follow && grid.hasSections()) {
        for (const jl_grid_section &s : grid.sections) bpm = std::max(bpm, s.bpm);
    }
    return bpm;
}

struct PhraseMarker {
    std::int64_t phrase = 0;                // 0-based phrase index from its grid's first phrase start; -1 where a section starts
    std::int64_t startBar = 0;              // 0-based bar of its grid (bars start on its bar phase)
    size_t section = 0;             // following the sections: which one; else 0
    double seconds = 0.0;           // where the phrase starts
    jl_phrase_state state = jl_phrase_locked;
    int offsetMs = 0;               // median signed offset of its bars
    double reanchorSeconds = NAN;   // first beat of a new grid inside it, if any
    double bpm = 0.0;               // its grid's tempo
};

// The bar a phrase count starts on: the grid's phrase phase when it is
// confident, else the first bar
inline std::int64_t firstPhraseBar(int phrasePhaseBars, float phraseConfidence, int barsPerPhrase) {
    if (phrasePhaseBars < 0 || phraseConfidence < jl_phrase_min_confidence || barsPerPhrase <= 0) return 0;
    // phrase_phase_bars is for 32-beat phrases; it also starts every shorter phrase
    return phrasePhaseBars % barsPerPhrase;
}

inline std::int64_t firstPhraseBar(const jl_beatgrid_summary &s, int barsPerPhrase) {
    return firstPhraseBar(s.phrase_phase_bars, s.phrase_confidence, barsPerPhrase);
}

namespace detail {

// The markers of one grid's phrases: bars[0..count) from barsFrom, a bar
// every barSeconds, phrases from firstBar, none starting at or after `end`
inline void gridPhrases(std::vector<PhraseMarker> &out, const jl_bar_stat *bars, std::int64_t count, double barsFrom,
                        double barSeconds, std::int64_t firstBar, int barsPerPhrase, double end, size_t section, double bpm,
                        uint8_t source, const std::vector<jl_beat_region> *regions) {
    std::int64_t phrase = 0;
    for (std::int64_t start = firstBar; start < count; start += barsPerPhrase, ++phrase) {
        const double seconds = barsFrom + static_cast<double>(start) * barSeconds;
        if (seconds >= end) break;
        const std::int64_t n = std::min<std::int64_t>(barsPerPhrase, count - start);
        PhraseMarker m;
        m.phrase = phrase;
        m.startBar = start;
        m.section = section;
        m.seconds = seconds;
        m.bpm = bpm;
        m.state = jl_classify_phrase(bars + start, static_cast<size_t>(n), source);

        std::vector<int> offsets;
        for (std::int64_t b = start; b < start + n; ++b) offsets.push_back(bars[b].offset_ms);
        std::nth_element(offsets.begin(), offsets.begin() + static_cast<std::ptrdiff_t>(offsets.size() / 2), offsets.end());
        m.offsetMs = offsets[offsets.size() / 2];

        if (m.state == jl_phrase_reanchor) {
            // The new grid's first beat: a stable region starting inside the
            // phrase, else the flagged bar
            const double phraseEnd = m.seconds + static_cast<double>(n) * barSeconds;
            for (size_t i = 0; regions && i < regions->size(); ++i) {
                const jl_beat_region &r = (*regions)[i];
                if (r.beat_count >= jl_beatgrid_min_stable_beats && !(r.flags & jl_region_quiet) &&
                    r.start_seconds >= m.seconds - 1e-6 && r.start_seconds < phraseEnd) {
                    m.reanchorSeconds = r.start_seconds;
                    break;
                }
            }
            for (std::int64_t b = start; std::isnan(m.reanchorSeconds) && b < start + n; ++b) {
                if (bars[b].flags & jl_bar_region_start) m.reanchorSeconds = barsFrom + static_cast<double>(b) * barSeconds;
            }
        }
        out.push_back(m);
    }
}

} // namespace detail

// Every marker over the track, `phraseBeats` (a multiple of 4) apart. With
// `follow` and more than one section: each section's phrases on its own
// grid from its own phrase phase, and a re-anchor marker where each section
// after the first begins; else the master grid's.
inline std::vector<PhraseMarker> phraseMarkers(const PhraseGrid &grid, int phraseBeats, bool follow = false) {
    std::vector<PhraseMarker> out;
    const int barsPerPhrase = std::max(1, phraseBeats / 4);
    const double never = std::numeric_limits<double>::infinity();
    if (follow && grid.hasSections()) {
        for (size_t k = 0; k < grid.sections.size(); ++k) {
            const jl_grid_section &s = grid.sections[k];
            if (!(s.bpm > 0.0) || static_cast<size_t>(s.first_bar) + s.bar_count > grid.sectionBars.size()) continue;
            if (k > 0) {
                PhraseMarker start;
                start.phrase = -1;
                start.section = k;
                start.seconds = s.start_seconds;
                start.state = jl_phrase_reanchor;
                start.reanchorSeconds = s.start_seconds;
                start.bpm = s.bpm;
                out.push_back(start);
            }
            const double end = k + 1 < grid.sections.size() ? grid.sections[k + 1].start_seconds : never;
            detail::gridPhrases(out, grid.sectionBars.data() + s.first_bar, static_cast<std::int64_t>(s.bar_count),
                                jl_section_beat_time(s, jl_section_first_bar_beat(s)), 4 * 60.0 / s.bpm,
                                firstPhraseBar(s.phrase_phase_bars, s.phrase_confidence, barsPerPhrase),
                                barsPerPhrase, end, k, s.bpm, grid.summary.source, nullptr);
        }
        return out;
    }
    const double bpm = grid.summary.bpm;
    if (!(bpm > 0.0) || grid.bars.empty()) return out;
    detail::gridPhrases(out, grid.bars.data(), static_cast<std::int64_t>(grid.bars.size()),
                        jl_beat_time(grid.summary, jl_first_bar_beat(grid.summary)), 4 * 60.0 / bpm,
                        firstPhraseBar(grid.summary, barsPerPhrase), barsPerPhrase, never, 0, bpm, grid.summary.source,
                        &grid.regions);
    return out;
}

// The grid that holds at `seconds`: its tempo and beat 0, for animation
// synced to the beat and jumps in phase. Following the sections, a section
// holds from its start or its first beat, whichever comes first (its beat 0
// can sit up to 25 ms before its start), as in the beat list (beatTimes).
inline GridAt gridAt(const PhraseGrid &grid, double seconds, bool follow) {
    GridAt out{ grid.summary.bpm, grid.summary.anchor_seconds };
    if (!follow || !grid.hasSections()) return out;
    double begin = 0.0;
    for (size_t k = 0; k < grid.sections.size(); ++k) {
        const jl_grid_section &s = grid.sections[k];
        if (k > 0) begin = std::max(begin, std::min(s.start_seconds, s.anchor_seconds));
        if (begin > seconds) break;
        if (s.bpm > 0.0) out = { s.bpm, s.anchor_seconds };
    }
    return out;
}

// Every beat from 0 to `duration`, ascending: the master grid's, or with
// `follow` and sections each section's own grid, from its first beat up to
// the next section's first beat. An earlier grid's beat closer than half
// its beat to the next grid's first beat is left out. Beats to jump, snap
// and loop on come from trustedGrid(grid) (PhraseMarkers.h).
inline std::vector<double> beatTimes(const PhraseGrid &grid, double duration, bool follow) {
    std::vector<double> out;
    if (!(duration > 0.0)) return out;
    auto addGrid = [&](double anchor, double bpm, double from, double to) {
        if (!(bpm >= 1.0) || !(bpm <= 1000.0) || !(to > from) || !std::isfinite(anchor)) return;
        const double period = 60.0 / bpm;
        for (double j = std::ceil((from - anchor) / period - 1e-9);; j += 1.0) {
            const double t = anchor + j * period;
            if (t >= to) break;
            if (t >= from - 1e-9) out.push_back(std::max(0.0, t));
        }
    };
    const double end = duration + 1e-9;
    if (follow && grid.hasSections()) {
        const std::vector<jl_grid_section> &sections = grid.sections;
        // Where each section's beats begin: the track's start, else its first beat
        std::vector<double> begin(sections.size(), 0.0);
        for (size_t k = 1; k < sections.size(); ++k) {
            begin[k] = std::max(begin[k - 1], std::min(sections[k].start_seconds, sections[k].anchor_seconds));
        }
        for (size_t k = 0; k < sections.size(); ++k) {
            const jl_grid_section &s = sections[k];
            if (!(s.bpm > 0.0)) continue;
            const double to = k + 1 < sections.size() ? std::min(end, begin[k + 1] - 0.5 * 60.0 / s.bpm) : end;
            addGrid(s.anchor_seconds, s.bpm, begin[k], to);
        }
    } else {
        addGrid(grid.summary.anchor_seconds, grid.summary.bpm, 0.0, end);
    }
    return out;
}

// ---------------------------------------------------------------------------
// Trusted sections
// ---------------------------------------------------------------------------

// A section's grid judged by its own bars: only the bars with a beat (the
// pulse level jl_classify_phrase counts) that is not off-beat say anything.
// Such a bar is good within kSectionFitMs of its grid beats with 3 in 4 of
// the beats it heard matched; the section fits with at least
// kSectionFitMinGood good bars, half or more of those judged. Whatever its
// bars say, a section whose tempo is outside kSectionTempoMin ..
// kSectionTempoMax of the master's does not fit: that is a multiple of the
// beat the analysis locked onto (a triple, a third), not a change of tempo.
constexpr int kSectionFitMs = 15;
constexpr size_t kSectionFitMinGood = 8;
constexpr double kSectionTempoMin = 0.45;
constexpr double kSectionTempoMax = 2.25;

struct SectionFit {
    size_t judged = 0;          // bars with a beat on them
    size_t good = 0;            // of those, on the section's grid
    bool tempoNear = true;      // within kSectionTempoMin .. kSectionTempoMax of the master's (or no master tempo)
    bool fits() const { return tempoNear && good >= kSectionFitMinGood && good * 2 >= judged; }
};

// Section `k`'s bars against its grid; nothing judged when it has no tempo
// or its bars are missing
inline SectionFit sectionFit(const PhraseGrid &grid, size_t k) {
    SectionFit fit;
    if (k >= grid.sections.size()) return fit;
    const jl_grid_section &s = grid.sections[k];
    if (!(s.bpm > 0.0) || static_cast<size_t>(s.first_bar) + s.bar_count > grid.sectionBars.size()) return fit;
    if (grid.summary.bpm > 0.0) {
        const double ratio = s.bpm / grid.summary.bpm;
        fit.tempoNear = ratio >= kSectionTempoMin && ratio <= kSectionTempoMax;
    }
    for (uint32_t i = 0; i < s.bar_count; ++i) {
        const jl_bar_stat &b = grid.sectionBars[s.first_bar + i];
        if (b.pulse < jl_phrase_no_pulse_level * jl_pulse_unit || (b.flags & jl_bar_offbeat)) continue;
        fit.judged++;
        if (std::abs(static_cast<int>(b.offset_ms)) <= kSectionFitMs &&
            static_cast<size_t>(b.matched) * 4 >= 3 * jl_bar_heard_beats(b, grid.summary.source)) {
            fit.good++;
        }
    }
    return fit;
}

inline bool sectionFits(const PhraseGrid &grid, size_t k) { return sectionFit(grid, k).fits(); }

// A section whose every beat is this close to one of the master grid's is
// on the master's beats
constexpr double kSameBeatSeconds = 0.001;

namespace detail {

// The master's beat nearest `seconds`, by number
inline std::int64_t masterBeatNear(const jl_beatgrid_summary &m, double seconds) {
    return std::llround((seconds - m.anchor_seconds) * m.bpm / 60.0);
}

// Whether section `s` places its beats on the master's, from its beat 0 to
// the end of its last bar: within kSameBeatSeconds and none gained or lost
inline bool onMasterBeats(const jl_beatgrid_summary &m, const jl_grid_section &s) {
    const double period = 60.0 / m.bpm;
    const std::int64_t last = jl_section_first_bar_beat(s) + 4 * static_cast<std::int64_t>(s.bar_count);
    const double from = s.anchor_seconds, to = jl_section_beat_time(s, last);
    const std::int64_t a = masterBeatNear(m, from), b = masterBeatNear(m, to);
    return b - a == last && std::fabs(from - (m.anchor_seconds + a * period)) <= kSameBeatSeconds &&
           std::fabs(to - (m.anchor_seconds + b * period)) <= kSameBeatSeconds;
}

// The master grid as a section from its beat nearest `from` (the track's
// start for the first section) up to `to`: its bar and phrase count carry
// on, and its bars are the master's bars starting before `to`, appended to
// `bars`
inline jl_grid_section masterSpan(const PhraseGrid &grid, bool first, double from, double to,
                                  std::vector<jl_bar_stat> &bars) {
    const jl_beatgrid_summary &m = grid.summary;
    const double period = 60.0 / m.bpm;
    const std::int64_t barBeat = jl_first_bar_beat(m);
    const std::int64_t beat0 = first ? 0 : std::max<std::int64_t>(0, masterBeatNear(m, from));
    const std::int64_t phase = ((barBeat - beat0) % 4 + 4) % 4;
    const std::int64_t firstBar = (beat0 + phase - barBeat) / 4;   // the master's bar its bar 0 is
    const std::int64_t have = static_cast<std::int64_t>(grid.bars.size());
    std::int64_t endBar = have;
    if (std::isfinite(to)) {
        endBar = num::toInt64(std::ceil(((to - m.anchor_seconds) / period - static_cast<double>(barBeat)) / 4.0 - 1e-9));
    }
    endBar = std::min(endBar, have);
    const std::int64_t count = std::max<std::int64_t>(0, endBar - firstBar);

    jl_grid_section s{};
    s.anchor_seconds = m.anchor_seconds + static_cast<double>(beat0) * period;
    s.start_seconds = first ? 0.0 : s.anchor_seconds;
    s.bpm = m.bpm;
    s.bar_phase = static_cast<int8_t>(phase);
    s.phrase_phase_bars = m.phrase_phase_bars >= 0
        ? static_cast<int8_t>(((m.phrase_phase_bars - firstBar) % 8 + 8) % 8) : m.phrase_phase_bars;
    s.phrase_confidence = m.phrase_confidence;
    s.first_bar = static_cast<uint32_t>(bars.size());
    s.bar_count = static_cast<uint32_t>(count);
    if (count > 0) bars.insert(bars.end(), grid.bars.begin() + firstBar, grid.bars.begin() + firstBar + count);
    return s;
}

// Whether a grid's phrase phase is one to count phrases from
inline bool confidentPhrasePhase(int phrasePhaseBars, float phraseConfidence) {
    return phrasePhaseBars >= 0 && phraseConfidence >= jl_phrase_min_confidence;
}

// Section `n`'s phrase phase (it is on the master's beats) in the bars of
// `span`, a master span: its phrases start on the same master beats; -1
// when they don't start on the span's bars
inline int phrasePhaseIn(const jl_beatgrid_summary &m, const jl_grid_section &span, const jl_grid_section &n) {
    const std::int64_t spanBar0 = masterBeatNear(m, span.anchor_seconds) + jl_section_first_bar_beat(span);
    const std::int64_t phrase0 = masterBeatNear(m, n.anchor_seconds) + jl_section_first_bar_beat(n) + 4 * n.phrase_phase_bars;
    const std::int64_t beats = phrase0 - spanBar0;
    if (beats % 4 != 0) return -1;
    return static_cast<int>(((beats / 4) % 8 + 8) % 8);
}

// A master span whose master's phrase phase is unconfident counts its
// phrases as a neighbouring section on the master's beats does, the more
// confident of the two (`before`, `after`: the fitting sections around it,
// or null); with neither, from its own first bar as before
inline void neighbourPhrasePhase(const jl_beatgrid_summary &m, jl_grid_section &span, const jl_grid_section *before,
                                 const jl_grid_section *after) {
    const jl_grid_section *from = nullptr;
    int phase = -1;
    for (const jl_grid_section *n : { before, after }) {
        if (!n || !confidentPhrasePhase(n->phrase_phase_bars, n->phrase_confidence) || !onMasterBeats(m, *n)) continue;
        if (from && n->phrase_confidence <= from->phrase_confidence) continue;
        const int p = phrasePhaseIn(m, span, *n);
        if (p < 0) continue;
        from = n;
        phase = p;
    }
    if (!from) return;
    span.phrase_phase_bars = static_cast<int8_t>(phase);
    span.phrase_confidence = from->phrase_confidence;
}

} // namespace detail

// The grid to place beats, jumps and loops on (beatTimes, gridAt,
// phraseMarkers read it as any grid). Every section that doesn't fit
// (sectionFits: its own bars, a tempo near the master's) gives way to the
// master grid over its span, neighbouring ones merged into one master
// section that starts on the master's beat nearest the first one's start;
// it counts phrases from the master's phrase phase, or where that is
// unconfident from a neighbouring section's on the master's beats
// (neighbourPhrasePhase). A fitting section on the master's beats
// (onMasterBeats) takes the master's exact tempo and beat, keeping its own
// bars and phrase count. So where the master grid holds, the beats are the
// master's without a join. A track on one grid, or without a master tempo,
// comes back as it is.
inline PhraseGrid trustedGrid(const PhraseGrid &grid) {
    const jl_beatgrid_summary &m = grid.summary;
    if (!grid.hasSections() || !(m.bpm >= 1.0) || !(m.bpm <= 1000.0) || !std::isfinite(m.anchor_seconds)) return grid;
    PhraseGrid out = grid;
    out.sections.clear();
    out.sectionBars.clear();
    const size_t n = grid.sections.size();
    for (size_t k = 0; k < n;) {
        const jl_grid_section &s = grid.sections[k];
        if (sectionFits(grid, k)) {
            jl_grid_section kept = s;
            kept.first_bar = static_cast<uint32_t>(out.sectionBars.size());
            out.sectionBars.insert(out.sectionBars.end(), grid.sectionBars.begin() + s.first_bar,
                                   grid.sectionBars.begin() + s.first_bar + s.bar_count);
            if (detail::onMasterBeats(m, s)) {
                kept.bpm = m.bpm;
                kept.anchor_seconds = m.anchor_seconds +
                                      static_cast<double>(detail::masterBeatNear(m, s.anchor_seconds)) * 60.0 / m.bpm;
            }
            out.sections.push_back(kept);
            ++k;
            continue;
        }
        size_t next = k + 1;
        while (next < n && !sectionFits(grid, next)) ++next;
        const double to = next < n ? grid.sections[next].start_seconds : std::numeric_limits<double>::infinity();
        jl_grid_section span = detail::masterSpan(grid, k == 0, s.start_seconds, to, out.sectionBars);
        if (!detail::confidentPhrasePhase(m.phrase_phase_bars, m.phrase_confidence)) {
            // Sections k - 1 and `next` fit (the span holds all that don't)
            detail::neighbourPhrasePhase(m, span, k > 0 ? &grid.sections[k - 1] : nullptr,
                                         next < n ? &grid.sections[next] : nullptr);
        }
        out.sections.push_back(span);
        k = next;
    }
    return out;
}

// Whether the grid changes where section `k` starts: a tempo of its own, or
// its beat 0 off the beats of the section before (by more than
// kSameBeatSeconds from a whole number of them). Where a master span meets
// a section on the master's beats (trustedGrid) the beats carry on and it
// does not.
inline bool gridChangesAt(const PhraseGrid &grid, size_t k) {
    if (k == 0 || k >= grid.sections.size()) return false;
    const jl_grid_section &before = grid.sections[k - 1], &s = grid.sections[k];
    if (!(before.bpm > 0.0) || !(s.bpm > 0.0) || std::fabs(s.bpm - before.bpm) > 1e-9 * s.bpm) return true;
    const double period = 60.0 / s.bpm;
    const double beats = (s.anchor_seconds - before.anchor_seconds) / period;
    return std::fabs(beats - std::round(beats)) * period > kSameBeatSeconds;
}

// Where a loop catches a phrase start (BeatJump.h makeLoop), on `grid` (the
// trusted grid): its phrase markers `phraseBeats` apart, and a section's
// start only where the grid changes there (gridChangesAt); elsewhere it is
// mid-phrase, and a loop caught by it would start off the phrase.
inline std::vector<double> loopPhraseStarts(const PhraseGrid &grid, int phraseBeats, bool follow) {
    std::vector<double> out;
    for (const PhraseMarker &m : phraseMarkers(grid, phraseBeats, follow)) {
        if (m.phrase < 0 && !gridChangesAt(grid, m.section)) continue;
        out.push_back(m.seconds);
    }
    return out;
}

// Share of phrases that are Locked, for the summary badge (section starts
// are not phrases)
inline double lockedPhraseShare(const std::vector<PhraseMarker> &markers) {
    size_t locked = 0, phrases = 0;
    for (const PhraseMarker &m : markers) {
        if (m.phrase < 0) continue;
        phrases++;
        locked += m.state == jl_phrase_locked;
    }
    return phrases ? static_cast<double>(locked) / static_cast<double>(phrases) : 0.0;
}

JL_COMPONENT_END
