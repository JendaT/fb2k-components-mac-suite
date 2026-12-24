#include "common/tests/Check.h"
#include "common/Colour.h"
#import <AppKit/AppKit.h>
#include <algorithm>
#include <random>

// Tests are linked with Foundation alone; this adds the other one from here.
__asm__(".linker_option \"-framework\", \"AppKit\"");

using namespace jl;

namespace {
struct Random {
    std::mt19937 engine{20261224};
    double unit() { return std::uniform_real_distribution<double>(0, 1)(engine); }
    Rgba colour() { return {unit(), unit(), unit(), unit()}; }
};

NSColor* colourIn(NSColorSpace* space, Rgba c) {
    const CGFloat v[4] = {c.r, c.g, c.b, c.a};
    return [NSColor colorWithColorSpace:space components:v count:4];
}

double difference(Rgba a, NSColor* b) {
    return std::max({std::fabs(a.r - b.redComponent), std::fabs(a.g - b.greenComponent), std::fabs(a.b - b.blueComponent),
                     std::fabs(a.a - b.alphaComponent)});
}
}

TEST(conversionsAsAppKit) {
    Random random;
    NSColorSpace *p3 = NSColorSpace.displayP3ColorSpace, *wide = NSColorSpace.extendedSRGBColorSpace;
    double toS = 0, toP = 0;
    for (int i = 0; i < 20000; ++i) {
        const Rgba c = random.colour();
        toS = std::max(toS, difference(toSrgb({c, ColourSpace::DisplayP3}), [colourIn(p3, c) colorUsingColorSpace:wide]));
        toP = std::max(toP, difference(toDisplayP3({c, ColourSpace::Srgb}),
                                       [colourIn(NSColorSpace.sRGBColorSpace, c) colorUsingColorSpace:p3]));
    }
    std::printf("largest difference from AppKit: to sRGB %.2g, to Display P3 %.2g\n", toS, toP);
    // ColorSync reads its matrices from profiles, which hold four decimals.
    CHECK(toS < 0.002);
    CHECK(toP < 0.002);
}

TEST(storedColoursAsAppKit) {
    Random random;
    for (int i = 0; i < 5000; ++i) {
        const auto argb = static_cast<std::uint32_t>(random.engine());
        NSColor* theirs = [NSColor colorWithDisplayP3Red:((argb >> 16) & 0xFF) / 255.0 green:((argb >> 8) & 0xFF) / 255.0
                                                    blue:(argb & 0xFF) / 255.0 alpha:((argb >> 24) & 0xFF) / 255.0];
        CHECK(difference(themeColour({argb}).value, theirs) < 1e-12);
        CHECK_EQ(Argb::from(themeColour({argb}).value).value, argb);
    }
}

// Scrobble reads its stored ARGB with colorWithRed:, which is sRGB; as a theme colour it would come out too strong.
TEST(scrobbleColoursAsAppKit) {
    const Argb orange{0xFFFF3300};
    NSColor* theirs = [[NSColor colorWithRed:1 green:0.2 blue:0 alpha:1] colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
    CHECK(difference(toDisplayP3({orange.rgba(), ColourSpace::Srgb}), theirs) < 0.002);
    CHECK(difference(themeColour(orange).value, theirs) > 0.1);
}

TEST(hueAsAppKit) {
    Random random;
    double there = 0, back = 0;
    for (int i = 0; i < 20000; ++i) {
        const Rgba c = random.colour();
        CGFloat h, s, b, a;
        [colourIn(NSColorSpace.sRGBColorSpace, c) getHue:&h saturation:&s brightness:&b alpha:&a];
        const Hsb ours = toHsb(c);
        const double turn = std::fabs(ours.h - h);
        there = std::max({there, std::min(turn, 1 - turn), std::fabs(ours.s - s), std::fabs(ours.b - b)});
        const Hsb wanted{c.r, c.g, c.b};
        NSColor* theirs = [[NSColor colorWithHue:wanted.h saturation:wanted.s brightness:wanted.b alpha:1]
            colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        back = std::max(back, difference(fromHsb(wanted), theirs));
    }
    std::printf("largest difference from AppKit: to HSB %.2g, from HSB %.2g\n", there, back);
    CHECK(there < 1e-12);
    CHECK(back < 1e-12);
}

// getHue: on a P3 colour reads the P3 numbers.
TEST(hueOfThemeColourAsAppKit) {
    const Colour c = themeColour({0xFFFF3300});
    CGFloat h, s, b, a;
    [colourIn(NSColorSpace.displayP3ColorSpace, c.value) getHue:&h saturation:&s brightness:&b alpha:&a];
    const Hsb own = toHsb(c.value);
    CHECK(std::max({std::fabs(own.h - h), std::fabs(own.s - s), std::fabs(own.b - b)}) < 1e-6);
    CHECK(std::fabs(toHsb(toSrgb(c)).h - h) > 0.01);
}
