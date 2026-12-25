//
//  TrackDecode.h
//  foo_jl_bpm_mac
//
//  Decodes a track through TrackFeed (core/bpm), and finds the tempo
//  references for its beat grid.
//

#pragma once

#include "../fb2k_sdk.h"
#include "CoreNamespace.h"
#include "bpm/TrackFeed.h"

#include <atomic>

namespace bpm JL_HIDDEN {

// Decodes `handle` from start to end. `progress` (optional) follows the
// decoded share of the track. Throws exception_aborted; other decode errors
// end up in `problem`.
DecodedTrack decodeTrack(const metadb_handle_ptr &handle, abort_callback &abort,
                         std::atomic<double> *progress = nullptr);

// Tempo references for the beat grid: the BPM tag, and TIDAL's tempo when
// its cache has the exact track (track ID or ISRC match)
BeatGridHints hintsFor(const metadb_handle_ptr &handle);

} // namespace bpm
