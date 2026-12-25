//
//  BpmJob.h
//  core/bpm/fb2k
//
//  One "Analyze BPM" run: the selected tracks and what was found for each.
//

#pragma once

#include <SDK/foobar2000.h>

#include "bpm/ReviewModel.h"
#include "bpm/TrackRow.h"

#include <vector>

JL_COMPONENT_BEGIN(bpm)

struct AnalysisJob {
    std::vector<metadb_handle_ptr> tracks;
    std::vector<TrackRow> rows;         // one for each of the tracks
};

// The finished run as the review window shows it. Main thread.
ReviewModel reviewOf(const AnalysisJob &job);

JL_COMPONENT_END
