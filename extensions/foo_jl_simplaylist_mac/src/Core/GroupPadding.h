//
//  GroupPadding.h
//  foo_simplaylist_mac
//
//  Padding rows after each group, and the Inline header style's album art
//  geometry. Pure C++, shared by the controller (row layout) and the view
//  (art drawing) so the two cannot disagree. Unit tested in
//  Tests/GroupPaddingTests.cpp.
//

#pragma once

#include <algorithm>
#include <cmath>

namespace simplaylist {

// Inline style (2): gap between the album art and the edges of the rows it
// covers, top and bottom.
constexpr double kInlineArtInset = 3.0;

// Inline style: rows the album art covers, at least one. The art is sized to
// fill whole rows so it always ends the same distance above whatever follows.
inline long inlineArtRows(double albumArtSize, double rowHeight) {
    if (!(rowHeight > 0.0)) return 0;
    albumArtSize = std::clamp(albumArtSize, 0.0, 1000.0);
    return std::max(1L, std::lround((albumArtSize + 2.0 * kInlineArtInset) / rowHeight));
}

// Inline style: drawn art size, within half a row of the configured size.
inline double inlineArtSize(double albumArtSize, double rowHeight) {
    return static_cast<double>(inlineArtRows(albumArtSize, rowHeight)) * rowHeight - 2.0 * kInlineArtInset;
}

// First reserve full rows for the cover and any caption. Then add spacing
// below whichever ends lower. Inset reserves one final row, shortened by
// PlaylistLayoutModel without changing the height of the cover rows.
inline long paddingRowsForGroup(long trackCount, long subgroupCount, double albumArtSize,
                                double rowHeight, long headerStyle, long spacingRows) {
    albumArtSize = std::clamp(albumArtSize, 0.0, 1000.0);

    if (headerStyle == 2) {
        const long contentRows = 1 + subgroupCount + trackCount;
        const long artOverhang = std::max(0L, inlineArtRows(albumArtSize, rowHeight) - contentRows);
        return artOverhang + std::max(0L, spacingRows);
    }

    const double padding = 6.0;
    const long minContentRows =
        (rowHeight > 0.0) ? static_cast<long>(std::ceil((albumArtSize + padding * 2.0) / rowHeight)) : 0;
    const long captionRows = headerStyle == 3 ? 1 : 0;
    const long overhang = std::max(0L, minContentRows + captionRows - trackCount - subgroupCount);
    return overhang + std::max(0L, spacingRows);
}

} // namespace simplaylist
