//
//  OutlinePath.cpp
//  foo_jl_shell
//

#include "shell/OutlinePath.h"

#include <cmath>
#include <cstddef>

JL_COMPONENT_BEGIN(shell)

namespace {

/// A corner as cubic curves. Each point is (along the edge the corner is
/// entered from, along the edge it leaves by), in radii from the vertex;
/// both corners are symmetric.
struct CurvePoint {
    double back, on;
};

/// A continuous corner (the layer's kCACornerCurveContinuous, as SwiftUI's
/// continuous RoundedRectangle draws it): three curves from
/// kContinuousExtent radii along one edge to as far along the other.
constexpr double kContinuousExtent = 1.528665;
constexpr CurvePoint kContinuousCurve[3][3] = {
    {{1.088490, 0}, {0.868407, 0}, {0.631494, 0.074911}},
    {{0.372824, 0.169060}, {0.169060, 0.372824}, {0.074911, 0.631494}},
    {{0, 0.868407}, {0, 1.088490}, {0, kContinuousExtent}},
};

/// A quarter circle, with the number CoreGraphics uses for its arcs.
constexpr double kArcHandle = 1 - 0.5522847498;
constexpr CurvePoint kArcCurve[3] = {{kArcHandle, 0}, {0, kArcHandle}, {0, 1}};

double length(const OutlineVertex& a, const OutlineVertex& b) { return std::abs(b.x - a.x) + std::abs(b.y - a.y); }

/// The unit vector along the axis-aligned edge from `a` to `b`.
Point direction(const OutlineVertex& a, const OutlineVertex& b) {
    const auto sign = [](double from, double to) { return static_cast<double>((to > from) - (to < from)); };
    return {sign(a.x, b.x), sign(a.y, b.y)};
}

}  // namespace

Path outlinePath(const std::vector<OutlineVertex>& outline) {
    using enum PathSegment::Kind;
    Path path;
    const std::size_t count = outline.size();
    if (count < 3) return path;
    // How far each corner reaches along its edges.
    std::vector<double> reach(count);
    std::vector<bool> continuous(count);
    for (std::size_t i = 0; i < count; ++i) {
        continuous[i] = outline[i].own && outline[i].radius > 0;
        reach[i] = outline[i].radius * (continuous[i] ? kContinuousExtent : 1);
    }
    for (std::size_t i = 0; i < count; ++i) {
        if (!continuous[i]) continue;
        const std::size_t before = (i + count - 1) % count, after = (i + 1) % count;
        if (reach[i] + reach[before] > length(outline[before], outline[i]) ||
            reach[i] + reach[after] > length(outline[i], outline[after])) {
            continuous[i] = false;  // no room: the plain arc, which always fits
            reach[i] = outline[i].radius;
        }
    }

    // From where the last corner ends on the closing edge, corner by corner.
    const OutlineVertex& last = outline[count - 1];
    const Point toward = direction(last, outline[0]);
    path.push_back({Move, {last.x + reach[count - 1] * toward.x, last.y + reach[count - 1] * toward.y}, {}, {}});
    for (std::size_t i = 0; i < count; ++i) {
        const OutlineVertex& vertex = outline[i];
        const double r = vertex.radius;
        if (r <= 0) {
            path.push_back({Line, {vertex.x, vertex.y}, {}, {}});
            continue;
        }
        const Point back = direction(vertex, outline[(i + count - 1) % count]);
        const Point on = direction(vertex, outline[(i + 1) % count]);
        const auto at = [&](CurvePoint p) {
            return Point{vertex.x + r * (p.back * back.x + p.on * on.x), vertex.y + r * (p.back * back.y + p.on * on.y)};
        };
        const auto add = [&](const CurvePoint (&curve)[3]) { path.push_back({Cubic, at(curve[0]), at(curve[1]), at(curve[2])}); };
        path.push_back({Line, at({continuous[i] ? kContinuousExtent : 1, 0}), {}, {}});
        if (continuous[i]) {
            for (const auto& curve : kContinuousCurve) add(curve);
        } else {
            add(kArcCurve);
        }
    }
    path.push_back({Close, {}, {}, {}});
    return path;
}

NotchedPanel notchedPanel(Size size, double radius, const Notches& notches, double scale) {
    const std::vector<OutlineVertex> outline = notchedOutline(size.w, size.h, radius, notches.leading, notches.trailing);
    const double width = hairline(scale);
    return {outlinePath(outline), outlinePath(insetOutline(outline, width / 2)), width};
}

JL_COMPONENT_END
