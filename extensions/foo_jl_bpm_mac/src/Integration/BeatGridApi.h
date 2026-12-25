//
//  BeatGridApi.h
//  foo_jl_bpm_mac
//
//  Grid values between the analysis and the service other components call
//  (shared/jl_beatgrid_types.h). The layouts are the same, bit for bit.
//

#pragma once

#include "bpm/GridTypes.h"
#include "../../../../shared/jl_beatgrid_types.h"

#include <bit>

JL_COMPONENT_BEGIN(bpm)

inline jl_beatgrid_summary apiOf(const GridSummary &v) { return std::bit_cast<jl_beatgrid_summary>(v); }
inline jl_beat_region apiOf(const GridRegion &v) { return std::bit_cast<jl_beat_region>(v); }
inline jl_bar_stat apiOf(const BarStat &v) { return std::bit_cast<jl_bar_stat>(v); }
inline jl_grid_section apiOf(const SectionRecord &v) { return std::bit_cast<jl_grid_section>(v); }

JL_COMPONENT_END
