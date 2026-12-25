//
//  GridProvider.h
//  core/bpm/fb2k
//
//  The beat grids behind the jl_beatgrid service (shared/jl_beatgrid_api.h):
//  stored per track in a metadb index keyed on path and subsong, analysed
//  one track at a time at background priority, the playing track first.
//

#pragma once

#include <SDK/foobar2000.h>

#include "bpm/BeatGridStore.h"
#include "bpm/GridQueue.h"
#include "common/Base.h"

#include <optional>

JL_COMPONENT_BEGIN(bpm)

// Any thread
GridStatus gridStatus(const metadb_handle_ptr &item);
std::optional<StoredGrid> loadGrid(const metadb_handle_ptr &item);

// Analyses the track unless it has a grid or waits for one. Main thread.
void requestGrid(const metadb_handle_ptr &item, bool urgent);

// Stores a grid from an analysis that decoded the track anyway ("Analyze
// BPM"), logs it and tells the consumers. Any thread.
void storeAnalysedGrid(const metadb_handle_ptr &item, const BeatGrid &grid, double seconds);

JL_COMPONENT_END
