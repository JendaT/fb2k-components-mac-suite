//
//  CurvePath.h
//
//  Where the plot is, and the smooth curve through its levels.
//

#pragma once

#include <vector>
#include "common/Geometry.h"

JL_COMPONENT_BEGIN(spectrum)

// Frequency runs along one side of the plot, level along the other: to the
// right and up, or in an upright panel up and to the right.
struct Plot {
    Point origin;                 // where both are 0
    double length = 0;            // of the frequency axis
    double height = 0;            // of the level axis
    bool upright = false;

    // Both 0..1.
    Point at(double frequency, double level) const {
        if (upright) return {origin.x + level * height, origin.y + frequency * length};
        return {origin.x + frequency * length, origin.y + level * height};
    }
    Rect rect() const { return upright ? Rect{origin.x, origin.y, height, length} : Rect{origin.x, origin.y, length, height}; }
};

// The curve through the levels, 0..1 and limited to that, each in the middle
// of its share of the axis. The first and the last are held flat out to the
// plot's edges, so the curve spans all of it.
//
// It never goes past two neighbouring levels: peaks stay where the data puts
// them. Between two levels on the floor the line is left out, so it meets the
// floor and stops instead of tracing the plot's edge where, or while, there is
// no signal.
Path curveLine(const Plot& plot, const std::vector<float>& levels);
// The area under it, floor included.
Path curveArea(const Plot& plot, const std::vector<float>& levels);

JL_COMPONENT_END
