#pragma once
#include "common/DragEntities.h"
#include <algorithm>
JL_COMPONENT_BEGIN(simplaylist)

// How long after a drop a slow reader can still have the promised URLs, from the drag's end and from its last read.
inline constexpr double kDragPromiseGraceSeconds = 5;
// And how long at most, from the drag's end, whatever is still reading: while they're there a quit would read them all in.
inline constexpr double kDragPromiseLongestSeconds = 120;
// Asking for one track's path took longer: the rest of the drag isn't asked. About half of what the host waits for a
// volume that doesn't answer.
inline constexpr double kSlowDragReadSeconds = 0.5;

// How long to leave a drag's promises there yet, with the times in seconds that only go forward. 0 or less is not at
// all. A read counts: clearing between two slow ones would copy a part of a selection, with no error.
constexpr double dragPromiseRetractWait(double now, double endedAt, double lastReadAt) {
    return std::min(std::max(endedAt, lastReadAt) + kDragPromiseGraceSeconds, endedAt + kDragPromiseLongestSeconds) - now;
}

// Whether a dragged track without a file goes as a URL and as text too: a remote one of a scheme a drop takes.
inline bool dragsAsUrl(std::string_view location) { return drag::isAllowedLocation(location) && !drag::isLocalLocation(location); }

JL_COMPONENT_END
