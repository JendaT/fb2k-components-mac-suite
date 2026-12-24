//
//  FrameStats.cpp
//  foo_jl_shell
//

#include "shell/FrameStats.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(shell)

FrameSummary FrameStats::summarize(double expectedIntervalSec, double slowFactor) const {
    FrameSummary s;
    const double expected = expectedIntervalSec > 0.0 ? expectedIntervalSec : 1.0 / 60.0;
    s.expectedIntervalMs = expected * 1000.0;
    if (m_intervals.empty()) return s;

    s.frames = m_intervals.size();

    const double slowThreshold = expected * slowFactor;
    double total = 0.0;
    double worst = 0.0;
    for (double v : m_intervals) {
        total += v;
        worst = std::max(worst, v);
        if (v > slowThreshold) ++s.slowFrames;
    }
    s.durationSec = total;
    s.meanFps = total > 0.0 ? static_cast<double>(s.frames) / total : 0.0;
    s.worstIntervalMs = worst * 1000.0;

    std::vector<double> sorted = m_intervals;
    std::sort(sorted.begin(), sorted.end());
    const auto rank = static_cast<std::size_t>(std::ceil(0.95 * static_cast<double>(sorted.size())));
    const std::size_t index = std::min(rank == 0 ? 0 : rank - 1, sorted.size() - 1);
    s.p95IntervalMs = sorted[index] * 1000.0;
    return s;
}

JL_COMPONENT_END
