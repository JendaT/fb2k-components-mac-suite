//
//  GroupPadding.h
//  foo_simplaylist_mac
//
//  Padding rows after each group, and the Inline header style's album art
//  geometry. Pure C++, shared by the controller (row layout) and the view
//  (art drawing) so the two cannot disagree. Unit tested in
//  tests/GroupPaddingTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)

// Inline style (2): gap between the album art and the edges of the rows it
// covers, top and bottom.
constexpr double kInlineArtInset = 3.0;

// Inline style: rows the album art covers, at least one. The art is sized to
// fill whole rows so it always ends the same distance above whatever follows.
inline int64_t inlineArtRows(double albumArtSize, double rowHeight) {
    if (!(rowHeight > 0.0)) return 0;
    albumArtSize = std::clamp(albumArtSize, 0.0, 1000.0);
    return std::max<int64_t>(1, std::llround((albumArtSize + 2.0 * kInlineArtInset) / rowHeight));
}

// Inline style: drawn art size, within half a row of the configured size.
inline double inlineArtSize(double albumArtSize, double rowHeight) {
    return static_cast<double>(inlineArtRows(albumArtSize, rowHeight)) * rowHeight - 2.0 * kInlineArtInset;
}

// First reserve full rows for the cover and any caption. Then add spacing
// below whichever ends lower. Inset reserves one final row, shortened by
// PlaylistLayoutModel without changing the height of the cover rows.
inline int64_t paddingRowsForGroup(int64_t trackCount, int64_t subgroupCount, double albumArtSize,
                                double rowHeight, int64_t headerStyle, int64_t spacingRows) {
    albumArtSize = std::clamp(albumArtSize, 0.0, 1000.0);

    if (headerStyle == 2) {
        const int64_t contentRows = 1 + subgroupCount + trackCount;
        const int64_t artOverhang = std::max<int64_t>(0, inlineArtRows(albumArtSize, rowHeight) - contentRows);
        return artOverhang + std::max<int64_t>(0, spacingRows);
    }

    const double padding = 6.0;
    const int64_t minContentRows =
        (rowHeight > 0.0) ? static_cast<int64_t>(std::ceil((albumArtSize + padding * 2.0) / rowHeight)) : 0;
    const int64_t captionRows = headerStyle == 3 ? 1 : 0;
    const int64_t overhang = std::max<int64_t>(0, minContentRows + captionRows - trackCount - subgroupCount);
    return overhang + std::max<int64_t>(0, spacingRows);
}

JL_COMPONENT_END
