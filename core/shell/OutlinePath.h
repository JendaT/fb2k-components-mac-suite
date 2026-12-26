//
//  OutlinePath.h
//  foo_jl_shell
//
//  What is drawn of a notched panel: its outline (ShellGeometry.h,
//  notchedOutline) as lines and curves, for the fill and for the hairline.
//  Points from the panel's top left, y down.
//

#pragma once

#include "common/Geometry.h"
#include "shell/ShellGeometry.h"

#include <vector>

JL_COMPONENT_BEGIN(shell)

/// `outline` as a closed path. Each corner is a circular arc of its radius,
/// or continuous for the panel's own corners where the edges have room for
/// that curve's longer run (they always do on a panel of any real size).
/// Empty for fewer than 3 corners.
Path outlinePath(const std::vector<OutlineVertex>& outline);

/// The two shapes of a panel with notches. The hairline is one device pixel
/// wide, just inside the edge like the border of a panel without notches.
struct NotchedPanel {
    Path fill, hairline;
    double hairlineWidth = 0;
};
NotchedPanel notchedPanel(Size size, double radius, const Notches& notches, double scale);

JL_COMPONENT_END
