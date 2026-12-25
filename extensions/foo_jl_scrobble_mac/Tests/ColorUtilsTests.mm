//
//  ColorUtilsTests.mm
//  foo_jl_scrobble_mac
//
//  The stored background colour as an NSColor and back
//

#import "../src/UI/ScrobbleColorUtils.h"

#include "common/tests/Check.h"

static bool same(NSColor *a, double r, double g, double b, double alpha) {
    NSColor *c = [a colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return fabs(c.redComponent - r) < 1e-6 && fabs(c.greenComponent - g) < 1e-6 && fabs(c.blueComponent - b) < 1e-6 && fabs(c.alphaComponent - alpha) < 1e-6;
}

TEST(from_the_setting) {
    @autoreleasepool {
        CHECK(same(ScrobbleColorFromARGB(0x80FF4001), 1, 64 / 255.0, 1 / 255.0, 128 / 255.0));
        CHECK(same(ScrobbleColorFromARGB(0), 0, 0, 0, 0));
        CHECK(same(ScrobbleColorFromARGBOrWindowBackground(0x01FFFFFF), 1, 1, 1, 1 / 255.0));
        CHECK([ScrobbleColorFromARGBOrWindowBackground(0x00FFFFFF) isEqual:NSColor.windowBackgroundColor]);
    }
}

// The parts are cut down to a whole number, not rounded
TEST(to_the_setting) {
    @autoreleasepool {
        CHECK_EQ(ScrobbleARGBFromColor([NSColor colorWithSRGBRed:1 green:0.5 blue:0 alpha:0.999]), 0xFEFF7F00u);
        CHECK_EQ(ScrobbleARGBFromColor([NSColor colorWithSRGBRed:0.002 green:0.0079 blue:1 alpha:1]), 0xFF0002FFu);
        // Outside of what sRGB has: brought to its edge
        CHECK_EQ(ScrobbleARGBFromColor([NSColor colorWithDisplayP3Red:0 green:1 blue:0 alpha:1]), 0xFF00FF00u);
        CHECK_EQ(ScrobbleARGBFromColor([NSColor colorWithDisplayP3Red:1 green:0 blue:0 alpha:1]), 0xFFFF0000u);
        CHECK_EQ(ScrobbleARGBFromColor([NSColor colorWithPatternImage:[[NSImage alloc] initWithSize:NSMakeSize(1, 1)]]), 0xFF000000u);
        int lost = 0;
        for (uint32_t v = 0; v < 256; ++v) lost += ScrobbleARGBFromColor(ScrobbleColorFromARGB(0xFF000000u | v << 16 | v << 8 | v)) != (0xFF000000u | v << 16 | v << 8 | v);
        CHECK_EQ(lost, 0);
    }
}
