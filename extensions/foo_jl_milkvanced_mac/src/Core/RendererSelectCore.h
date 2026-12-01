//
//  RendererSelectCore.h
//  foo_jl_milkvanced_mac
//
//  Picks the single view allowed to render. Pure C++, header-only.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace milk {

struct RendererCandidate {
    bool visible = false;     // in a window, not hidden, window visible, not miniaturised/occluded
    uint64_t shownSeq = 0;    // bumped each time the view is shown or claimed
};

// Index of the view that should render, or -1.
// The visible candidate with the highest shownSeq wins (earliest index on a tie).
// With no visible candidate the current one (if still a valid index) is kept, so an
// all-hidden moment doesn't churn the active view; it draws nothing while hidden anyway.
// windowIndex: the standalone window's view while that window is open (-1 = closed). It
// always wins, visible or not: a miniaturised or occluded window draws nothing itself,
// and no panel takes over while the window is open.
inline int pickActiveRenderer(const std::vector<RendererCandidate> &candidates, int current,
                              int windowIndex = -1) {
    if (windowIndex >= 0 && (size_t)windowIndex < candidates.size()) return windowIndex;
    int best = -1;
    for (size_t i = 0; i < candidates.size(); i++) {
        if (!candidates[i].visible) continue;
        if (best < 0 || candidates[i].shownSeq > candidates[(size_t)best].shownSeq) best = (int)i;
    }
    if (best >= 0) return best;
    if (current >= 0 && (size_t)current < candidates.size()) return current;
    return -1;
}

} // namespace milk
