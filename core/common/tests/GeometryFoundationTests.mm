#include "common/tests/Check.h"
#include "common/Geometry.h"
#import <Foundation/Foundation.h>
#include <random>

// Apple's MacTypes.h has a Rect and a Point too, so no using namespace jl.
using jl::intersection, jl::intersects, jl::unite;

namespace {
NSRect ns(const jl::Rect& r) { return NSMakeRect(r.x, r.y, r.w, r.h); }
bool same(const jl::Rect& a, NSRect b) { return a == jl::Rect{b.origin.x, b.origin.y, b.size.width, b.size.height}; }
}

// On a coarse grid, so that edges often touch, coincide or are empty.
TEST(rectsAsFoundation) {
    std::mt19937 engine(20261224);
    const auto pick = [&](int low, int high) { return std::uniform_int_distribution<int>(low, high)(engine) / 2.0; };
    for (int i = 0; i < 100000; ++i) {
        const jl::Rect a{pick(-8, 8), pick(-8, 8), pick(0, 10), pick(0, 10)}, b{pick(-8, 8), pick(-8, 8), pick(0, 10), pick(0, 10)};
        const jl::Point p{pick(-10, 18), pick(-10, 18)};
        CHECK_EQ(a.empty(), static_cast<bool>(NSIsEmptyRect(ns(a))));
        CHECK_EQ(a.contains(p), static_cast<bool>(NSMouseInRect(NSMakePoint(p.x, p.y), ns(a), YES)));
        CHECK_EQ(a.contains(p), static_cast<bool>(NSPointInRect(NSMakePoint(p.x, p.y), ns(a))));
        CHECK_EQ(intersects(a, b), static_cast<bool>(NSIntersectsRect(ns(a), ns(b))));
        CHECK(same(intersection(a, b), NSIntersectionRect(ns(a), ns(b))));
        CHECK(same(unite(a, b), NSUnionRect(ns(a), ns(b))));
        CHECK(same(a.inset(1.5, -0.5), NSInsetRect(ns(a), 1.5, -0.5)));
        CHECK_EQ(a.centre().x, NSMidX(ns(a)));
        CHECK_EQ(a.centre().y, NSMidY(ns(a)));
    }
}
