//
//  TrackRow.h
//  core/bpm
//
//  One track of an "Analyze BPM" run and what was found for it. Filled by the
//  analysis, then handed to the review window, which is the only reader once
//  the analysis has finished.
//

#pragma once

#include "common/Base.h"

#include <optional>
#include <string>

JL_COMPONENT_BEGIN(bpm)

enum class ResultSource {
    None,
    Tidal,     // TIDAL catalogue, matched by track ID or ISRC
    Analysis,  // decoded and analysed on this computer
};

struct TrackRow {
    std::string currentTag;            // existing BPM tag text, may be empty
    std::optional<double> currentBpm;  // currentTag parsed
    bool hasIsrc = false;
    bool isTidalStream = false;        // tidal:// entry: no file to decode or tag
    bool isLocalFile = false;          // decodable and taggable

    ResultSource source = ResultSource::None;
    double bpm = 0.0;                  // unrounded
    double strength = 0.0;             // local analysis only, see TempoResult
    std::string problem;               // why there is no result
};

JL_COMPONENT_END
