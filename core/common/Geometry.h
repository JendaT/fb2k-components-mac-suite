#pragma once
#include "common/Base.h"
JL_BEGIN
// Points. double, because CGFloat is. x to the right; y runs as in the component's view today (section 4, "Origin").
// right() and bottom() are the far edges: in a view with y up, bottom() is the upper one.
struct Point { double x = 0, y = 0; bool operator==(const Point&) const = default; };
struct Size { double w = 0, h = 0; bool operator==(const Size&) const = default; };
struct Rect {
    double x = 0, y = 0, w = 0, h = 0;
    double right() const { return x + w; }
    double bottom() const { return y + h; }
    bool empty() const { return !(w > 0 && h > 0); }                                  // NSIsEmptyRect
    bool contains(Point p) const { return p.x >= x && p.x < right() && p.y >= y && p.y < bottom(); }   // NSPointInRect, flipped
    Point centre() const { return {x + w / 2, y + h / 2}; }
    Rect inset(double dx, double dy) const { return {x + dx, y + dy, w - 2 * dx, h - 2 * dy}; }   // may turn negative, which is empty
    bool operator==(const Rect&) const = default;
};
bool intersects(const Rect& a, const Rect& b);
Rect intersection(const Rect& a, const Rect& b);                                      // empty is {0,0,0,0}
Rect unite(const Rect& a, const Rect& b);                                             // an empty one doesn't count
double hairline(double scale);                                                        // 1 / scale
double snap(double v, double scale); double snapDown(double v, double scale); double snapUp(double v, double scale);   // to device pixels
// Where an image goes to fit in the box or to cover it, centred; {0,0,0,0} if either is empty. The part of an image that
// covers a box, for a platform that crops: aspectFit(box size, {0, 0, image.w, image.h}).
Rect aspectFit(Size image, const Rect& box); Rect aspectFill(Size image, const Rect& box);

struct PathSegment { enum class Kind { Move, Line, Cubic, Close } kind; Point a, b, c; };   // Move and Line: a. Cubic: two control points, then the end
using Path = std::vector<PathSegment>;
void addLines(Path& path, const std::vector<Point>& points, bool close = false);      // one more part: to the first point, then a line to each
struct Shape {                                                                        // rounded rectangles and ellipses stay what they are, so CoreGraphics builds the same curves as today
    enum class Kind { Rect, Rounded, Ellipse, Path } kind = Kind::Rect;
    Rect rect; double radius = 0; Path path;
    static Shape of(const Rect& r) { return {Kind::Rect, r, 0, {}}; }
    static Shape rounded(const Rect& r, double radius) { return {Kind::Rounded, r, radius, {}}; }   // the platform limits it to half of each side, one by one, as CoreGraphics does
    static Shape ellipse(const Rect& r) { return {Kind::Ellipse, r, 0, {}}; }
    static Shape of(Path p) { return {Kind::Path, {}, 0, std::move(p)}; }
};
JL_END
