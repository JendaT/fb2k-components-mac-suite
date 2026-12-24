#include "common/Geometry.h"
#include <algorithm>
#include <cmath>
JL_BEGIN
bool intersects(const Rect& a, const Rect& b) {
    return !a.empty() && !b.empty() && a.x < b.right() && b.x < a.right() && a.y < b.bottom() && b.y < a.bottom();
}

Rect intersection(const Rect& a, const Rect& b) {
    if (!intersects(a, b)) return {};
    const double x = std::max(a.x, b.x), y = std::max(a.y, b.y);
    return {x, y, std::min(a.right(), b.right()) - x, std::min(a.bottom(), b.bottom()) - y};
}

Rect unite(const Rect& a, const Rect& b) {
    if (a.empty()) return b.empty() ? Rect{} : b;
    if (b.empty()) return a;
    const double x = std::min(a.x, b.x), y = std::min(a.y, b.y);
    return {x, y, std::max(a.right(), b.right()) - x, std::max(a.bottom(), b.bottom()) - y};
}

// A view outside a window can report a scale of 0.
double hairline(double scale) { return scale > 0 ? 1 / scale : 1; }
double snap(double v, double scale) { return scale > 0 ? std::round(v * scale) / scale : v; }
double snapDown(double v, double scale) { return scale > 0 ? std::floor(v * scale) / scale : v; }
double snapUp(double v, double scale) { return scale > 0 ? std::ceil(v * scale) / scale : v; }

namespace {
Rect withAspect(Size image, const Rect& box, bool cover) {
    if (!(image.w > 0 && image.h > 0) || box.empty()) return {};
    const double aspect = image.w / image.h;
    Size s{box.w, box.h};
    // The side that decides stays exactly the box's.
    if ((aspect > box.w / box.h) != cover) s.h = box.w / aspect;
    else s.w = box.h * aspect;
    return {box.x + (box.w - s.w) / 2, box.y + (box.h - s.h) / 2, s.w, s.h};
}
}

Rect aspectFit(Size image, const Rect& box) { return withAspect(image, box, false); }
Rect aspectFill(Size image, const Rect& box) { return withAspect(image, box, true); }

void addLines(Path& path, const std::vector<Point>& points, bool close) {
    if (points.empty()) return;
    path.reserve(path.size() + points.size() + (close ? 1 : 0));
    auto kind = PathSegment::Kind::Move;
    for (const Point& p : points) {
        path.push_back({kind, p, {}, {}});
        kind = PathSegment::Kind::Line;
    }
    if (close) path.push_back({PathSegment::Kind::Close, {}, {}, {}});
}

Shape Shape::rounded(const Rect& r, double radius) {
    return {Kind::Rounded, r, std::max(0.0, std::min({radius, r.w / 2, r.h / 2})), {}};
}
JL_END
