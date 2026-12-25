//
//  FrameStats.h
//  foo_jl_shell
//
//  Pure C++ (no SDK, no AppKit): summarises frame intervals measured while
//  the shell is being resized. Unit-tested by Tests/FrameStatsTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(shell)

// One measured interaction: a window resize or a divider drag.
//
// Each interval is the time between two display-link callbacks with at
// least one resize step between them. A main thread that is busy laying out
// or drawing delays the callback, so stalls show up as long intervals.
struct FrameSummary {
    std::size_t frames = 0;          // intervals measured
    double durationSec = 0.0;        // sum of the intervals
    double meanFps = 0.0;            // frames / duration
    double p95IntervalMs = 0.0;      // 95th percentile interval (nearest rank)
    double worstIntervalMs = 0.0;    // longest interval
    std::size_t slowFrames = 0;      // intervals longer than slowFactor x expected
    double expectedIntervalMs = 0.0; // one refresh of the display
};

class FrameStats {
public:
    void reset() { m_intervals.clear(); }

    // Adds one interval in seconds. Zero and negative values are ignored.
    void addInterval(double seconds) {
        if (seconds > 0.0) m_intervals.push_back(seconds);
    }

    std::size_t intervalCount() const { return m_intervals.size(); }

    // expectedIntervalSec is one display refresh; <= 0 falls back to 60 Hz.
    FrameSummary summarize(double expectedIntervalSec, double slowFactor = 1.5) const;

private:
    std::vector<double> m_intervals;
};

/// One interaction at a time, measured from its first resize step until 0.35 s
/// after the last. Times in seconds on any steady clock.
class FrameMeterSession {
public:
    /// A resize step. True if it is being measured; otherwise the caller
    /// starts its ticks and calls begin.
    bool note(double now) {
        lastActivity_ = now;
        return running_;
    }
    /// `source` names the interaction, `fps` is the display's most frames per
    /// second, 0 or less if unknown.
    void begin(std::string source, int fps);
    /// One tick a frame. True when the interaction has ended.
    bool tick(double now);
    /// The log line, none after fewer than 3 frames.
    std::optional<std::string> report() const;
    void stop() { running_ = false; }
    bool running() const { return running_; }

private:
    FrameStats stats_;
    std::string source_;
    double lastActivity_ = 0, previousTick_ = 0, expected_ = 0;
    bool running_ = false;
};

JL_COMPONENT_END
