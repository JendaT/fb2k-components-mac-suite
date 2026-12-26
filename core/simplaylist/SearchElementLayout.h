//
//  SearchElementLayout.h
//  foo_simplaylist_mac
//
//  Where the parts of the search element are: the field at its own height, the strip at its content's, the rest the
//  Browser's and the results', which cover it. Each is cut to what is there. Points, y down. Tested by
//  tests/SearchElementLayoutTests.cpp.
//

#pragma once

#include "SearchField.h"
#include "common/Geometry.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

struct SearchElementLayout {
    Rect field, strip, rest;
};

// stripHeight: the strip's at that width (SearchStrip::heightFor).
inline SearchElementLayout layoutSearchElement(Size size, double stripHeight) {
    const double field = std::min(SearchFieldModel::kBarHeight, size.h);
    const double strip = std::min(stripHeight, std::max(0.0, size.h - field));
    const double top = field + strip;
    return {{0, 0, size.w, field}, {0, field, size.w, strip}, {0, top, size.w, std::max(0.0, size.h - top)}};
}

JL_COMPONENT_END
