#include "common/tests/Check.h"
#include "common/Colour.h"
#include <initializer_list>
#include <limits>

using namespace jl;

namespace {
void checkRgba(Rgba got, Rgba want, double tolerance) {
    CHECK_NEAR(got.r, want.r, tolerance);
    CHECK_NEAR(got.g, want.g, tolerance);
    CHECK_NEAR(got.b, want.b, tolerance);
    CHECK_NEAR(got.a, want.a, tolerance);
}
constexpr double kNaN = std::numeric_limits<double>::quiet_NaN();
}

TEST(storedColours) {
    const Rgba c = Argb{0x80FF3300}.rgba();
    checkRgba(c, {1, 0.2, 0, 128 / 255.0}, 1e-7);
    for (std::uint32_t v = 0; v < 256; ++v) CHECK_EQ(Argb::from(Argb{v * 0x01010101u}.rgba()).value, v * 0x01010101u);
    CHECK_EQ(Argb::from({0.5, -3, 7, 1}).value, 0xFF8000FFu);     // 127.5 rounds up
    CHECK_EQ(Argb::from({kNaN, 0, 0, 1}).value, 0xFF000000u);
    CHECK_EQ(themeColour({0xFF102030}).space, ColourSpace::DisplayP3);
    CHECK(themeColour({0xFF102030}).value == Argb{0xFF102030}.rgba());
}

TEST(colourSpaces) {
    // P3's red in sRGB, unclamped: the numbers CSS Color 4 gives
    checkRgba(toSrgb({{1, 0, 0, 0.5}, ColourSpace::DisplayP3}), {1.0930663, -0.2267421, -0.1501345, 0.5}, 2e-6);
    checkRgba(toDisplayP3({{1, 0, 0, 1}, ColourSpace::Srgb}), {0.9174876, 0.2002867, 0.1385607, 1}, 2e-6);
    const Rgba c{0.2, 0.7, 0.4, 0.3};
    CHECK(toSrgb({c, ColourSpace::Srgb}) == c);
    CHECK(toDisplayP3({c, ColourSpace::DisplayP3}) == c);
    for (double v = 0; v <= 1; v += 0.125) {                       // the same white point: greys stay
        checkRgba(toSrgb({{v, v, v, 1}, ColourSpace::DisplayP3}), {v, v, v, 1}, 1e-6);
    }
    for (const Rgba& p : {Rgba{0, 1, 0, 1}, Rgba{0.1, 0.02, 0.9, 1}, c}) {
        checkRgba(toDisplayP3({toSrgb({p, ColourSpace::DisplayP3}), ColourSpace::Srgb}), p, 1e-5);
    }
    CHECK(clamped({1.09, -0.2, kNaN, 2}) == (Rgba{1, 0, 0, 1}));
}

TEST(hueSaturationBrightness) {
    const auto is = [](Rgba c, double h, double s, double b) {
        const Hsb got = toHsb(c);
        CHECK_NEAR(got.h, h, 1e-6);
        CHECK_NEAR(got.s, s, 1e-6);
        CHECK_NEAR(got.b, b, 1e-6);
        checkRgba(fromHsb(got, c.a), c, 1e-6);
    };
    is({1, 0, 0, 1}, 0, 1, 1);
    is({0, 1, 0, 1}, 1 / 3.0, 1, 1);
    is({0, 0, 0.5, 0.25}, 2 / 3.0, 1, 0.5);
    is({1, 0, 0.5, 1}, 11 / 12.0, 1, 1);
    is({0.5, 0.5, 0.5, 1}, 0, 0, 0.5);
    is({0, 0, 0, 1}, 0, 0, 0);
    is({0.75, 0.5, 0.25, 1}, 1 / 12.0, 2 / 3.0, 0.75);
    checkRgba(fromHsb({1, 1, 1}), {1, 0, 0, 1}, 1e-6);             // hue 1 is red again
    checkRgba(fromHsb({0, 2, 3}), {1, 0, 0, 1}, 1e-6);

    // Outside 0..1 the way back clamps, so a P3 colour goes there and back in its own numbers
    const Colour red{{1, 0, 0, 1}, ColourSpace::DisplayP3};
    const Hsb outside = toHsb(toSrgb(red));
    CHECK(outside.s > 1.1 && outside.b > 1.05);
    CHECK(clamped(fromHsb(outside)) == fromHsb(outside));
    CHECK(fromHsb(toHsb(red.value)) == red.value);
}

TEST(mixing) {
    const Rgba a{0, 0.5, 1, 1}, b{1, 0.5, 0, 0};
    CHECK(mix(a, b, 0) == a);
    CHECK(mix(a, b, 1) == b);
    CHECK(mix(a, b, 0.25) == (Rgba{0.25, 0.5, 0.75, 0.75}));
}

TEST(contrasts) {
    const Rgba white{1, 1, 1, 1}, black{0, 0, 0, 1};
    CHECK_NEAR(luminance(white), 1, 1e-12);
    CHECK_EQ(luminance(black), 0);
    CHECK_NEAR(luminance({0.5, 0.5, 0.5, 1}), 0.2140411, 1e-6);
    CHECK_NEAR(luminance({1, 0, 0, 1}), 0.2126, 1e-12);
    CHECK_NEAR(contrast(white, black), 21, 1e-9);
    CHECK_EQ(contrast(black, white), contrast(white, black));
    CHECK_NEAR(contrast(white, Argb{0xFF767676}.rgba()), 4.54, 0.005);   // the lightest grey that passes on white
}

TEST(readableText) {
    const Rgba white{1, 1, 1, 1}, black{0, 0, 0, 1};
    const Rgba fine{0.1, 0.1, 0.3, 1};
    CHECK(readableOn(white, fine, 4.5) == fine);

    // Kept on its side, moved no further than it takes, its alpha kept
    const Rgba pale = readableOn(white, {0.7, 0.7, 1, 0.5}, 4.5);
    CHECK(contrast(white, pale) >= 4.5);
    CHECK_NEAR(contrast(white, pale), 4.5, 0.01);
    CHECK(pale.b > pale.r);
    CHECK_EQ(pale.a, 0.5);

    // On this grey both sides reach 4.5, so wanted decides; its alpha is kept both ways
    const Rgba middle{0.46, 0.46, 0.46, 1};
    CHECK(contrast(middle, white) >= 4.5 && contrast(middle, black) >= 4.5);
    const Rgba darker = readableOn(middle, {0.40, 0.40, 0.40, 0.5}, 4.5);
    const Rgba lighter = readableOn(middle, {0.52, 0.52, 0.52, 0.5}, 4.5);
    CHECK(luminance(darker) < luminance(middle) && contrast(middle, darker) >= 4.5);
    CHECK(luminance(lighter) > luminance(middle) && contrast(middle, lighter) >= 4.5);
    CHECK_EQ(darker.a, 0.5);
    CHECK_EQ(lighter.a, 0.5);

    // On a mid grey, darker text can't reach 7:1, so it goes through to the other side
    const Rgba grey{0.35, 0.35, 0.35, 1};
    const Rgba flipped = readableOn(grey, {0.3, 0.3, 0.3, 1}, 6);
    CHECK(contrast(grey, flipped) >= 6);
    CHECK(luminance(flipped) > luminance(grey));

    CHECK(readableOn({0.5, 0.5, 0.5, 1}, {0.4, 0.4, 0.4, 1}, 21) == black);
    CHECK(readableOn({0.2, 0.2, 0.2, 1}, {0.4, 0.4, 0.4, 1}, 21) == white);

    for (int i = 0; i <= 20; ++i) {
        for (int j = 0; j <= 20; ++j) {
            const Rgba back{i / 20.0, 0.5, 1 - i / 20.0, 1}, text{0.5, j / 20.0, 0.2, 1};
            CHECK(contrast(back, readableOn(back, text, 4.5)) >= 4.5);   // black or white reaches 4.5 on any colour
        }
    }
}
