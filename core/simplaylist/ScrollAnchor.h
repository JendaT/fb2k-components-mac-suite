//
//  ScrollAnchor.h
//  foo_simplaylist_mac
//
//  Where a list is scrolled to. ScrollAnchorCodec.h stores it.
//

#pragma once

#include "common/Base.h"

#include <cstddef>

JL_COMPONENT_BEGIN(simplaylist)

// A position in a playlist: a track, and how far the viewport's top is below that track's row.
// Negative when a header or padding sits above the track, inside the viewport.
struct ScrollAnchor {
    size_t index = 0;
    double offset = 0;
};

JL_COMPONENT_END
