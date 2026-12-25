//
//  GridLog.cpp
//  core/bpm
//

#include "bpm/GridLog.h"

#include <cmath>
#include <cstdint>

JL_COMPONENT_BEGIN(bpm)

namespace {

// Two decimals, halves up, as foobar2000 formats a number
std::string decimals(double value) {
    std::string digits = std::to_string(static_cast<std::int64_t>(std::floor(std::fabs(value) * 100.0 + 0.5)));
    if (digits.size() < 3) digits.insert(0, 3 - digits.size(), '0');
    digits.insert(digits.size() - 2, ".");
    return value < 0 ? "-" + digits : digits;
}

} // namespace

std::string gridLogLine(const StoredGrid &grid, double seconds, std::string_view path) {
    std::string out;
    if (!grid.available) {
        out = "Beat grid: none, no steady pulse (" + decimals(seconds) + " s): ";
        return out.append(path);
    }
    const GridSummary &summary = grid.summary;
    const std::size_t grids = grid.sections.empty() ? 1 : grid.sections.size();
    const bool network = summary.source == static_cast<std::uint8_t>(BeatSource::BeatThis);
    out = std::string("Beat grid (") + (network ? "Beat This!" : "classic") + "): " + decimals(summary.bpm) + " BPM, " +
          std::to_string(grid.regions.size()) + (grid.regions.size() == 1 ? " region, " : " regions, ") + std::to_string(grids) +
          (grids > 1 ? " grids, " : " grid, ") + std::to_string(std::llround(lockedShare(grid.bars, summary.source) * 100.0)) +
          "% of bars locked, ";
    if (summary.bar_phase < 0) {
        out += "bar phase unknown";
    } else {
        out += "bars on beat " + std::to_string(summary.bar_phase) + ", phrases on bar " + std::to_string(summary.phrase_phase_bars) +
               " (confidence " + decimals(summary.phrase_confidence) + ")";
    }
    out += " (" + decimals(seconds) + " s): ";
    return out.append(path);
}

JL_COMPONENT_END
