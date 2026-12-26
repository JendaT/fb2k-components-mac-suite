//
//  IntakeWatchStreams.h
//  foo_jl_intake
//
//  What IntakeWatcher (core) needs of the Mac: FSEvents.
//
//  The events come on a queue of their own, which only copies them and hands
//  them on, so a stream can be ended there and waited for from any lane.
//
//  Thread-safety: every function may be called from any thread.
//

#pragma once

#include <cstddef>

#include "IntakeNames.h"
#include "intake/IntakeWatcher.h"

namespace intake JL_HIDDEN {

WatchHost watchHostOnMac();

// The id of the latest event on this Mac (FSEventsGetCurrentEventId).
WatchEventId currentWatchEventId();

// Streams created and not yet released, process-wide (for tests). A
// replaced stream counts until its delayed release.
size_t liveWatchStreams();

} // namespace intake
