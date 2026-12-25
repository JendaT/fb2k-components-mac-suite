#include "spectrum/CurvePath.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(spectrum)

namespace {
using Kind = PathSegment::Kind;

// x is the frequency, y the level.
std::vector<Point> knotsOf(const std::vector<float>& levels) {
    std::vector<Point> knots;
    if (levels.empty()) return knots;
    const auto level = [&](std::size_t i) { return std::clamp<double>(levels[i], 0.0, 1.0); };
    const std::size_t n = levels.size();
    knots.reserve(n + 2);
    knots.push_back({0.0, level(0)});
    for (std::size_t i = 0; i < n; ++i) knots.push_back({(static_cast<double>(i) + 0.5) / static_cast<double>(n), level(i)});
    knots.push_back({1.0, level(n - 1)});
    return knots;
}

// Steffen's monotone cubic tangents, one per knot.
std::vector<double> tangentsOf(const std::vector<Point>& k) {
    const std::size_t n = k.size();
    std::vector<double> slope(n - 1), tangent(n, 0.0);
    for (std::size_t i = 0; i + 1 < n; ++i) {
        const double h = k[i + 1].x - k[i].x;
        slope[i] = h > 0 ? (k[i + 1].y - k[i].y) / h : 0.0;
    }
    tangent[0] = slope[0];
    tangent[n - 1] = slope[n - 2];
    for (std::size_t i = 1; i + 1 < n; ++i) {
        const double s0 = slope[i - 1], s1 = slope[i];
        if (s0 * s1 <= 0) continue;  // local extremum or flat: zero tangent
        const double h0 = k[i].x - k[i - 1].x, h1 = k[i + 1].x - k[i].x;
        const double pm = (s0 * h1 + s1 * h0) / (h0 + h1);
        const double limit = std::min({std::fabs(s0), std::fabs(s1), 0.5 * std::fabs(pm)});
        tangent[i] = (s0 > 0 ? 2.0 : -2.0) * limit;
    }
    return tangent;
}

// The line starts on its own; the area goes on from the path's end, at the
// first knot. The plot maps straight lines to straight lines, so control
// points go through it too.
void addCurve(Path& path, const Plot& plot, const std::vector<Point>& k, bool line) {
    constexpr double kFloor = 0.001;
    const std::vector<double> tangent = tangentsOf(k);
    bool lifted = line;
    for (std::size_t i = 0; i + 1 < k.size(); ++i) {
        if (line && k[i].y <= kFloor && k[i + 1].y <= kFloor) { lifted = true; continue; }
        if (lifted) { path.push_back({Kind::Move, plot.at(k[i].x, k[i].y), {}, {}}); lifted = false; }
        const double third = (k[i + 1].x - k[i].x) / 3.0;
        path.push_back({Kind::Cubic, plot.at(k[i].x + third, k[i].y + tangent[i] * third),
                        plot.at(k[i + 1].x - third, k[i + 1].y - tangent[i + 1] * third), plot.at(k[i + 1].x, k[i + 1].y)});
    }
}
}

Path curveLine(const Plot& plot, const std::vector<float>& levels) {
    Path path;
    const std::vector<Point> k = knotsOf(levels);
    if (k.empty()) return path;
    path.reserve(k.size() + 1);
    addCurve(path, plot, k, true);
    return path;
}

Path curveArea(const Plot& plot, const std::vector<float>& levels) {
    Path path;
    const std::vector<Point> k = knotsOf(levels);
    if (k.empty()) return path;
    path.reserve(k.size() + 4);
    path.push_back({Kind::Move, plot.at(0.0, 0.0), {}, {}});
    path.push_back({Kind::Line, plot.at(k[0].x, k[0].y), {}, {}});
    addCurve(path, plot, k, false);
    path.push_back({Kind::Line, plot.at(1.0, 0.0), {}, {}});
    path.push_back({Kind::Close, {}, {}, {}});
    return path;
}

JL_COMPONENT_END
