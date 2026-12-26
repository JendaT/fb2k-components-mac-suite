//
//  TreeLines.h
//  foo_plorg
//
//  The lines that join a row of the tree to its folder and to the rows below.
//

#pragma once

#include "common/Geometry.h"
#include "plorg/PlaylistNode.h"

#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct TreeLine {
    Point from, to;
};

struct TreeRowMetrics {
    double textX = 0;   // where the row's name begins
    double indent = 0;  // per level
    double height = 0;
};

// In the row's coordinates, y down.
std::vector<TreeLine> treeLines(const PlaylistNode &node, const Nodes &roots, const TreeRowMetrics &row);

JL_COMPONENT_END
