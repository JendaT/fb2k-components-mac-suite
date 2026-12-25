#pragma once

//
// jl_beatgrid_types.h — beat grid values shared by BPM Analyzer (the
// provider) and the components that draw them (Waveform Seekbar), plus the
// phrase-marker rules, under their global names. All of it is
// core/common/BeatGridTypes.h, which explains the grid model.
//
// ABI: these structs cross the dylib boundary inside pfc::array_t (see
// jl_beatgrid_api.h). Their layouts are FROZEN for the service GUID there.
//

#include "common/BeatGridTypes.h"

#include <cstddef>
#include <cstdint>

using jl::jl_beat_region, jl::jl_bar_stat, jl::jl_beatgrid_summary, jl::jl_grid_section;
using jl::jl_region_quiet, jl::jl_beatgrid_min_stable_beats;
using jl::jl_bar_region_start, jl::jl_bar_offbeat, jl::jl_pulse_unit;
using jl::jl_beatgrid_source, jl::jl_beatgrid_source_classic, jl::jl_beatgrid_source_beat_this;
using jl::jl_beatgrid_uncertain_strength, jl::jl_phrase_min_confidence;
using jl::jl_beat_time, jl::jl_first_bar_beat, jl::jl_section_beat_time, jl::jl_section_first_bar_beat, jl::jl_master_section;
using jl::jl_phrase_state, jl::jl_phrase_locked, jl::jl_phrase_drifting, jl::jl_phrase_broken, jl::jl_phrase_no_pulse,
    jl::jl_phrase_reanchor;
using jl::jl_phrase_locked_ms, jl::jl_phrase_drifting_ms, jl::jl_phrase_locked_share, jl::jl_phrase_broken_share,
    jl::jl_phrase_no_pulse_level;
using jl::jl_bar_heard_beats, jl::jl_classify_phrase;
