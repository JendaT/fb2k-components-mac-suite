//
//  TrackDecode.h
//  core/bpm/fb2k
//
//  Decodes a track through TrackFeed (core/bpm), and finds the tempo
//  references for its beat grid.
//

#pragma once

#include <SDK/foobar2000.h>

#include "bpm/TrackFeed.h"

#include <atomic>

JL_COMPONENT_BEGIN(bpm)

// Decodes `handle` from start to end. `share` (optional) follows the
// decoded share of the track. Throws exception_aborted; other decode errors
// end up in `problem`.
DecodedTrack decodeTrack(const metadb_handle_ptr &handle, abort_callback &abort, std::atomic<double> *share = nullptr);

// Tempo references for the beat grid: the BPM tag, and TIDAL's tempo when
// its cache has the exact track (track ID or ISRC match)
BeatGridHints hintsFor(const metadb_handle_ptr &handle);

JL_COMPONENT_END
