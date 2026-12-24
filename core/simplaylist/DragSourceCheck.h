//
//  DragSourceCheck.h
//  foo_simplaylist_mac
//
//  The check that guards a playlist Move: are the items captured at drag start
//  still where they were? No foobar2000 SDK dependency; unit tested in
//  tests/ReorderPlannerTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// True only if every captured position is below itemCount and
// sameAt(k, positions[k]) holds, where k is the position's place in the list.
// sameAt is never called with an out-of-range position.
//
// An empty list is false: nothing was captured, so there is nothing to act on.
template <typename SameAt>
bool allStillInPlace(const std::vector<size_t> &positions, size_t itemCount, SameAt &&sameAt) {
    if (positions.empty()) return false;
    for (size_t k = 0; k < positions.size(); k++) {
        if (positions[k] >= itemCount || !sameAt(k, positions[k])) return false;
    }
    return true;
}

JL_COMPONENT_END
