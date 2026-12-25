#include "common/BeatGridTypes.h"
#include "common/DecorationTypes.h"
#include "common/tests/Check.h"
#include <cstddef>
using namespace jl;

// They cross from one component to another, so on both systems every field stays where it is.
static_assert(offsetof(jl_beat_region, beat_count) == 16 && offsetof(jl_beat_region, flags) == 20);
static_assert(offsetof(jl_bar_stat, matched) == 1 && offsetof(jl_bar_stat, pulse) == 2 && offsetof(jl_bar_stat, flags) == 3);
static_assert(offsetof(jl_beatgrid_summary, tempo_strength) == 16 && offsetof(jl_beatgrid_summary, bar_phase) == 20 &&
              offsetof(jl_beatgrid_summary, phrase_phase_bars) == 21 && offsetof(jl_beatgrid_summary, phrase_confidence) == 24 && offsetof(jl_beatgrid_summary, source) == 28);
static_assert(offsetof(jl_grid_section, bar_phase) == 24 && offsetof(jl_grid_section, phrase_phase_bars) == 25 &&
              offsetof(jl_grid_section, phrase_confidence) == 28 && offsetof(jl_grid_section, first_bar) == 32 && offsetof(jl_grid_section, bar_count) == 36);
static_assert(sizeof(jl_icon_id) == 4 && jl_icon_arrow_right == 8 && jl_rgba(1, 2, 3, 4) == 0x01020304u && jl_rgba_g(0x01020304u) == 2);

TEST(beatTimes) {
    jl_beatgrid_summary grid{};
    CHECK_EQ(jl_beat_time(grid, 5), 0.0);
    grid.bpm = 120;
    grid.anchor_seconds = 0.25;
    grid.bar_phase = -1;
    CHECK_EQ(jl_first_bar_beat(grid), 0);
    grid.bar_phase = 3;
    CHECK_EQ(jl_beat_time(grid, jl_first_bar_beat(grid)), 1.75);
    CHECK_EQ(jl_beat_time(grid, 6'000'000'000), 0.25 + 3e9);      // more than a long holds on Windows
    const jl_grid_section s = jl_master_section(grid, 7);
    CHECK(s.bar_count == 7 && s.first_bar == 0 && s.start_seconds == 0);
    CHECK_EQ(jl_section_beat_time(s, jl_section_first_bar_beat(s)), 1.75);
}

TEST(phraseStates) {
    const jl_bar_stat good{2, 4, 64, 0}, late{-15, 4, 64, 0}, off{40, 4, 64, 0}, missed{0, 1, 64, 0}, quiet{0, 0, 10, 0}, offbeat{0, 0, 64, jl_bar_offbeat}, starts{0, 4, 64, jl_bar_region_start};
    const auto state = [](std::vector<jl_bar_stat> bars, std::uint8_t source = jl_beatgrid_source_classic) { return jl_classify_phrase(bars.data(), bars.size(), source); };
    CHECK(state({}) == jl_phrase_no_pulse);
    CHECK(state({good, good, good, good}) == jl_phrase_locked);
    CHECK(state({late, late, late, good}) == jl_phrase_drifting);
    CHECK(state({off, off, off, good}) == jl_phrase_broken);
    CHECK(state({missed, missed, missed, missed}) == jl_phrase_broken);
    CHECK(state({quiet, offbeat, quiet, good}) == jl_phrase_no_pulse);
    CHECK(state({quiet, quiet, quiet, starts}) == jl_phrase_reanchor);
    const jl_bar_stat sparse{0, 1, 16, 0};                         // one beat heard, and it matched
    CHECK(state({sparse, sparse, sparse, sparse}, jl_beatgrid_source_beat_this) == jl_phrase_locked);
    CHECK(state({sparse, sparse, sparse, sparse}) == jl_phrase_broken);
}
