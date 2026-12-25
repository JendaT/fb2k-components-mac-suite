//
//  FrameStats.cpp
//  foo_jl_shell
//

#include "shell/FrameStats.h"

#include "common/Numbers.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(shell)

namespace {
constexpr double kIdleTimeout = 0.35;     // after the last step
constexpr std::size_t kMinimumFrames = 3;
}  // namespace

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

void FrameMeterSession::begin(std::string source, int fps) {
    running_ = true;
    source_ = std::move(source);
    stats_.reset();
    previousTick_ = lastActivity_;
    expected_ = 1.0 / (fps > 0 ? fps : 60);
}

bool FrameMeterSession::tick(double now) {
    if (!running_) return false;
    // An interval counts only with a resize step inside it: pauses within a
    // drag would dilute the numbers.
    if (lastActivity_ > previousTick_) stats_.addInterval(now - previousTick_);
    previousTick_ = now;
    if (now - lastActivity_ <= kIdleTimeout) return false;
    running_ = false;
    return true;
}

std::optional<std::string> FrameMeterSession::report() const {
    const FrameSummary s = stats_.summarize(expected_);
    if (s.frames < kMinimumFrames) return std::nullopt;
    return source_ + ": " + num::fixed(s.durationSec, 2) + " s, " + std::to_string(s.frames) + " frames, " +
           num::fixed(s.meanFps, 1) + " fps on a " + num::fixed(1000.0 / s.expectedIntervalMs, 0) + " Hz display; p95 " +
           num::fixed(s.p95IntervalMs, 1) + " ms, worst " + num::fixed(s.worstIntervalMs, 1) + " ms, " +
           std::to_string(s.slowFrames) + " slow (> " + num::fixed(s.expectedIntervalMs * 1.5, 1) + " ms)";
}

JL_COMPONENT_END
