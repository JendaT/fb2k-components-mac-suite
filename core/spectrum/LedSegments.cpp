#include "spectrum/LedSegments.h"
#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(spectrum)

LedGrid ledGrid(double height, double scale) {
    constexpr double kPitch = 4.0, kGap = 1.0;
    LedGrid grid;
    if (height < 2 * kPitch) return grid;
    const double pixel = 1.0 / std::max(scale, 1.0);
    const auto snapped = [pixel](double v) { return std::round(v / pixel) * pixel; };
    grid.pitch = std::max(2 * pixel, snapped(kPitch));
    grid.lit = grid.pitch - std::max(pixel, snapped(kGap));
    grid.height = height;
    grid.count = static_cast<int>(std::ceil(height / grid.pitch));
    return grid;
}

int LedGrid::segments(double level) const {
    // A level that ends a hair into a segment doesn't light it.
    constexpr double kHair = 0.05;
    return std::clamp(static_cast<int>(std::ceil(std::clamp(level, 0.0, 1.0) * height / pitch - kHair)), 0, count);
}

double LedGrid::levelOf(double level) const { return std::min(1.0, segments(level) * pitch / height); }

const std::vector<LedGlow::Run>& LedGlow::glow(const std::vector<int>& lit, int segments, double now, double seconds) {
    const auto perBar = static_cast<std::size_t>(std::max(segments, 0));
    if (_bars != lit.size() || _litAt.size() != lit.size() * perBar) {
        _bars = lit.size();
        _litAt.assign(_bars * perBar, -std::numeric_limits<double>::infinity());
    }
    _runs.clear();
    for (std::size_t bar = 0; bar < _bars; ++bar) {
        double* litAt = _litAt.data() + bar * perBar;
        const int bright = std::clamp(lit[bar], 0, segments);
        std::fill_n(litAt, bright, now);
        for (int i = bright; i < segments; ++i) {
            const double left = 1.0 - (now - litAt[i]) / seconds;
            if (!(left > 0.0)) continue;
            const int step = std::min(kSteps - 1, static_cast<int>(left * kSteps));
            if (!_runs.empty() && _runs.back().bar == bar && _runs.back().to == i && _runs.back().step == step) ++_runs.back().to;
            else _runs.push_back({bar, i, i + 1, step});
        }
    }
    return _runs;
}

JL_COMPONENT_END
