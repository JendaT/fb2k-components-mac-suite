#include "common/tests/Check.h"
#include "common/Geometry.h"
#include <limits>

using namespace jl;

namespace {
constexpr double kNaN = std::numeric_limits<double>::quiet_NaN();
}

TEST(emptyRects) {
    CHECK(Rect{}.empty());
    CHECK((Rect{1, 1, 0, 5}.empty()));
    CHECK((Rect{1, 1, 5, -1}.empty()));
    CHECK((Rect{1, 1, kNaN, 5}.empty()));
    CHECK((!Rect{1, 1, 0.001, 5}.empty()));
}

TEST(edgesAndCentre) {
    const Rect r{10, 20, 30, 40};
    CHECK_EQ(r.right(), 40);
    CHECK_EQ(r.bottom(), 60);
    CHECK((r.centre() == Point{25, 40}));
    CHECK(r.contains({10, 20}));
    CHECK(r.contains({39.999, 59.999}));
    CHECK(!r.contains({40, 30}));
    CHECK(!r.contains({20, 60}));
    CHECK(!r.contains({9.999, 30}));
    CHECK((r.inset(5, 10) == Rect{15, 30, 20, 20}));
    CHECK((r.inset(-1, 0) == Rect{9, 20, 32, 40}));
    CHECK(r.inset(16, 0).empty());
}

TEST(rectsTogether) {
    const Rect a{0, 0, 10, 10};
    CHECK(intersects(a, {9, 9, 5, 5}));
    CHECK(!intersects(a, {10, 0, 5, 5}));                          // edges that touch
    CHECK(!intersects(a, {5, 5, 0, 5}));                           // an empty one inside
    CHECK((intersection(a, {4, 6, 20, 2}) == Rect{4, 6, 6, 2}));
    CHECK((intersection(a, {10, 0, 5, 5}) == Rect{}));
    CHECK((unite(a, {20, -5, 5, 5}) == Rect{0, -5, 25, 15}));
    CHECK((unite(a, {50, 50, 0, 9}) == a));
    CHECK((unite({50, 50, 0, 9}, a) == a));
    CHECK((unite({50, 50, 0, 9}, {1, 1, -1, 2}) == Rect{}));
}

TEST(pixels) {
    CHECK_EQ(hairline(2), 0.5);
    CHECK_EQ(hairline(1.5), 1 / 1.5);
    CHECK_EQ(snap(10.3, 2), 10.5);
    CHECK_EQ(snap(10.25, 2), 10.5);
    CHECK_EQ(snap(-10.25, 2), -10.5);                              // halves go away from 0, as std::round
    CHECK_EQ(snapDown(10.9, 2), 10.5);
    CHECK_EQ(snapUp(10.1, 2), 10.5);
    CHECK_EQ(snapDown(-0.1, 1), -1);
    CHECK_EQ(snap(7, 1.25), 9 / 1.25);
    for (const double none : {0.0, -1.0, kNaN}) {                  // no window yet
        CHECK_EQ(hairline(none), 1);
        CHECK_EQ(snap(10.3, none), 10.3);
        CHECK_EQ(snapDown(10.3, none), 10.3);
        CHECK_EQ(snapUp(10.3, none), 10.3);
    }
}

TEST(imagesInBoxes) {
    const Rect box{10, 20, 200, 100};
    CHECK((aspectFit({400, 100}, box) == Rect{10, 45, 200, 50}));
    CHECK((aspectFit({50, 50}, box) == Rect{60, 20, 100, 100}));
    CHECK((aspectFit({2, 1}, box) == box));
    CHECK((aspectFill({400, 100}, box) == Rect{-90, 20, 400, 100}));
    CHECK((aspectFill({50, 50}, box) == Rect{10, -30, 200, 200}));
    CHECK((aspectFill({2, 1}, box) == box));
    CHECK((aspectFit({0, 50}, box) == Rect{}));
    CHECK((aspectFill({50, 50}, {1, 1, 0, 5}) == Rect{}));
    // The part of a 300 x 100 image that covers a square
    CHECK((aspectFit({40, 40}, {0, 0, 300, 100}) == Rect{100, 0, 100, 100}));
}

TEST(pathsOfLines) {
    using Kind = PathSegment::Kind;
    Path p;
    addLines(p, {});
    CHECK(p.empty());
    addLines(p, {{1, 2}, {3, 4}});
    addLines(p, {{5, 6}, {7, 8}, {9, 9}}, true);
    CHECK_EQ(p.size(), 6);
    const Kind kinds[] = {Kind::Move, Kind::Line, Kind::Move, Kind::Line, Kind::Line, Kind::Close};
    const Point points[] = {{1, 2}, {3, 4}, {5, 6}, {7, 8}, {9, 9}, {}};
    for (std::size_t i = 0; i < p.size(); ++i) {
        CHECK_EQ(p[i].kind, kinds[i]);
        CHECK(p[i].a == points[i]);
    }
}

TEST(shapes) {
    const Rect r{0, 0, 20, 8};
    CHECK_EQ(Shape::rounded(r, 3).radius, 3);
    CHECK_EQ(Shape::rounded(r, 30).radius, 4);
    CHECK_EQ(Shape::rounded(r, -1).radius, 0);
    CHECK_EQ(Shape::rounded({0, 0, -5, 8}, 3).radius, 0);
    CHECK_EQ(Shape::rounded(r, 3).kind, Shape::Kind::Rounded);
    CHECK_EQ(Shape::ellipse(r).kind, Shape::Kind::Ellipse);
    CHECK(Shape::of(r).rect == r);
    CHECK_EQ(Shape::of(Path{{PathSegment::Kind::Move, {}, {}, {}}}).path.size(), 1);
}
