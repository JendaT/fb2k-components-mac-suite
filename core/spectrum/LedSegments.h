//
//  LedSegments.h
//
//  Bars split into LED segments: how the height divides into them, and how
//  long a segment that the level has left still glows.
//

#pragma once

#include <cstddef>
#include <vector>
#include "common/Base.h"

JL_COMPONENT_BEGIN(spectrum)

// Segments of 4 points, 1 of them dark, on whole device pixels: every segment
// and gap is as crisp as the next. A bar lights whole segments only.
struct LedGrid {
    double pitch = 0;                             // from one segment to the next; 0: too low for segments
    double lit = 0;                               // the lit part of it
    double height = 0;                            // of the plot
    int count = 0;                                // the last one may be cut off

    explicit operator bool() const { return count > 0; }
    int segments(double level) const;             // lit at a level of 0..1
    double levelOf(double level) const;           // the level those segments show
};
LedGrid ledGrid(double height, double scale);

// A segment the level has left fades out over a time, so a falling level
// trails off like a phosphor.
class LedGlow {
public:
    // Brightness goes down in so many steps, to draw all segments of one step
    // at once.
    static constexpr int kSteps = 8;
    // Neighbouring segments of a bar in the same step, `to` not included.
    // Step kSteps - 1 is the brightest.
    struct Run { std::size_t bar = 0; int from = 0, to = 0, step = 0; };

    // `lit` is how many of its `segments` each bar lights now, `now` in seconds.
    const std::vector<Run>& glow(const std::vector<int>& lit, int segments, double now, double seconds);
    void clear() { _litAt.clear(); }

private:
    std::vector<double> _litAt;                   // bar by bar, when each segment was last lit
    std::size_t _bars = 0;
    std::vector<Run> _runs;
};

JL_COMPONENT_END
