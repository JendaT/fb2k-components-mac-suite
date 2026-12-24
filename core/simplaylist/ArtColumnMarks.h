//
//  ArtColumnMarks.h
//  foo_simplaylist_mac
//
//  What a redraw of the art column marks. A layer keeps what it drew, so rows scrolled away and back bring no
//  draw of their own, and a cover answered while they were away would stay a placeholder. So the part of the
//  column outside the view stays marked, and what comes back into view draws the column there and nothing else.
//
//  All on whole device pixels of the view's own layer, as a clear and a draw cut across a pixel leave it blended
//  twice. It's the view's own grid and not the window's: a scroll moves the layer, and doesn't draw it again.
//
//  No I/O and no SDK.
//

#pragma once

#include <algorithm>
#include <cmath>

#include "ArtSize.h"
#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

struct ArtMarkRect {
    double x = 0;
    double y = 0;
    double width = 0;
    double height = 0;
};

inline double artPixelsDown(double coordinate, double scale) {
    const double pixelsPerPoint = scale > 0 ? scale : 1.0;
    return std::floor(coordinate * pixelsPerPoint) / pixelsPerPoint;
}

inline double artPixelsUp(double coordinate, double scale) {
    const double pixelsPerPoint = scale > 0 ? scale : 1.0;
    return std::ceil(coordinate * pixelsPerPoint) / pixelsPerPoint;
}

// Where what's marked for art ends on the right. Up to the column's width at most, which is where a row's pixels
// start, so a draw that stops there can leave the rows out. A width on no whole pixel loses the pixel it ends in,
// which holds nothing art draws: rounding out instead would clear a selected row's first pixel, with no row drawn
// to put it back. A cover wider than its column is past that anyway, and all of it has to be in.
inline double artColumnRightEdge(double columnWidth, double largestSide, double scale) {
    const double reach = artColumnReach(columnWidth, largestSide);
    return reach > columnWidth ? artPixelsUp(reach, scale) : artPixelsDown(columnWidth, scale);
}

// What a cover's arrival redraws, all of what's in view of the column, or nothing with none in view.
inline ArtMarkRect artColumnInView(double columnWidth, double largestSide, double scale, double visibleX, double visibleY,
                                   double visibleWidth, double visibleHeight) {
    if (!(columnWidth > 0) || !(visibleWidth > 0) || !(visibleHeight > 0)) return ArtMarkRect{};
    const double left = artPixelsDown(std::max(visibleX, 0.0), scale);
    const double right = std::min(artColumnRightEdge(columnWidth, largestSide, scale), artPixelsUp(visibleX + visibleWidth, scale));
    if (right <= left) return ArtMarkRect{};
    const double top = artPixelsDown(visibleY, scale);
    return ArtMarkRect{left, top, right - left, artPixelsUp(visibleY + visibleHeight, scale) - top};
}

// Up to four: above the view, below it, and in the rows it shows, left of it when it's scrolled sideways and
// right of it in a panel narrower than the column.
struct ArtColumnOutside {
    ArtMarkRect rects[4];
    int count = 0;
};

// The part of [0, right) x [0, height) outside the view. Each edge that faces the view goes away from it, so a mark
// takes in no pixel that's in view, which would be a draw per scroll tick. A pixel the view's edge cuts is in view
// until the next scroll marks it. A view with nothing in view has all of it, which draws when it's back. The art
// column's right is artColumnRightEdge; with album colors on, a cover's wash crosses the view's full width, and so
// that is the right.
inline ArtColumnOutside outsideViewUpTo(double right, double scale, double height, double visibleX, double visibleY,
                                        double visibleWidth, double visibleHeight) {
    ArtColumnOutside out;
    if (!(right > 0) || !(height > 0)) return out;
    const auto add = [&out](double x, double y, double width, double height) {
        out.rects[out.count++] = ArtMarkRect{x, y, width, height};
    };
    const double aboveEnd = std::clamp(artPixelsDown(visibleY, scale), 0.0, height);
    const double belowStart = std::clamp(artPixelsUp(visibleY + visibleHeight, scale), 0.0, height);
    if (aboveEnd > 0) add(0, 0, right, aboveEnd);
    if (belowStart < height) add(0, belowStart, right, height - belowStart);
    if (belowStart > aboveEnd) {
        const double leftEnd = std::min(artPixelsDown(visibleX, scale), right);
        const double rightStart = std::max(artPixelsUp(visibleX + visibleWidth, scale), 0.0);
        if (leftEnd > 0) add(0, aboveEnd, leftEnd, belowStart - aboveEnd);
        if (rightStart < right) add(rightStart, aboveEnd, right - rightStart, belowStart - aboveEnd);
    }
    return out;
}

// The part of the column outside the view.
inline ArtColumnOutside artColumnOutsideView(double columnWidth, double largestSide, double scale, double height, double visibleX,
                                             double visibleY, double visibleWidth, double visibleHeight) {
    if (!(columnWidth > 0) || !(height > 0)) return ArtColumnOutside{};
    return outsideViewUpTo(artColumnRightEdge(columnWidth, largestSide, scale), scale, height, visibleX, visibleY, visibleWidth,
                           visibleHeight);
}

}  // namespace art
JL_COMPONENT_END
