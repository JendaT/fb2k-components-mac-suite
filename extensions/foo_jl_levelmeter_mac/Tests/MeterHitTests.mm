//
//  MeterHitTests.mm
//  foo_jl_levelmeter_mac
//
//  What a click resets, against core/levelmeter/tests/fixtures/hits.txt.
//
// TEST_DEPS: src/UI/MeterRenderer.mm

#import "../src/UI/MeterRenderer.h"
#include "levelmeter/tests/Fixture.h"
#include "levelmeter/tests/HitTable.h"
#include <memory>

using namespace jl::levelmeter;

TEST(before_the_first_drawing_nothing_is_hit) {
    meter::MeterRenderer r;
    CHECK(r.hitTest(CGPointMake(0, 0)) == HitArea::None);
    CHECK(r.hitTest(CGPointMake(2, 2)) == HitArea::None);
}

TEST(what_a_click_resets) {
    @autoreleasepool {
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(NULL, 600, 300, 8, 0, space, (uint32_t)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
        checkFixture(hit_table::table([&](double w, double h, const DisplaySettings &s, const Snapshot &snap) {
            auto r = std::make_shared<meter::MeterRenderer>();
            r->draw(ctx, CGRectMake(0, 0, w, h), s, snap);
            return [r](double x, double y) { return r->hitTest(CGPointMake(x, y)); };
        }), JL_FIXTURES "/../../../../core/levelmeter/tests/fixtures/hits.txt");
        NSGraphicsContext.currentContext = nil;
        CGContextRelease(ctx);
    }
}
