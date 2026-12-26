//
//  TreeLines.cpp
//  foo_plorg
//

#include "plorg/TreeLines.h"

JL_COMPONENT_BEGIN(plorg)

namespace {

constexpr double kHalfTriangle = 7;  // from the end of an indent to the middle of the folder's triangle
constexpr double kGapToText = 6;

bool isLast(const PlaylistNode &node, const Nodes &roots) {
    const Nodes &siblings = node.parent() ? node.parent()->children() : roots;
    return siblings.back().get() == &node;
}

const PlaylistNode *above(const PlaylistNode *node, int levels) {
    for (; node && levels > 0; levels--) node = node->parent();
    return node;
}

} // namespace

std::vector<TreeLine> treeLines(const PlaylistNode &node, const Nodes &roots, const TreeRowMetrics &row) {
    std::vector<TreeLine> out;
    if (!node.parent()) return out;
    const double middle = row.height / 2;
    out.push_back({{row.textX - row.indent - kHalfTriangle, middle}, {row.textX - kGapToText, middle}});
    for (int k = 0; above(&node, k + 1); k++) {
        const double x = row.textX - ((k + 1) * row.indent + kHalfTriangle);
        if (k == 0) {
            out.push_back({{x, 0}, {x, isLast(node, roots) ? middle : row.height}});
            continue;
        }
        // Twice as far up as the folder this line belongs to, so from the third level on lines are missing or go on
        // below the last row.
        const PlaylistNode *folder = above(&node, 2 * k);
        if (folder && !isLast(*folder, roots)) out.push_back({{x, 0}, {x, row.height}});
    }
    return out;
}

JL_COMPONENT_END
