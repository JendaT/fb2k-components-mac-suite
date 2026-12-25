#include "album_art/HeroBackdrop.h"
#include "album_art/tests/BackdropSamples.h"
#include "common/tests/Check.h"
#include <cstdlib>

using namespace jl;
using namespace jl::album_art;

// The last bits of the arithmetic differ between processors, so a byte may be one off here. HeroBackdropMacTests.mm
// asks for the same bytes where the reference was recorded.
TEST(asRecorded) {
    for (int i = 0; i < samples::kCount; ++i) {
        const Bytes cover = samples::cover(i);
        const palette::Palette colours = palette::paletteFromPixels(cover.data(), 64, 64, 256, true);
        for (const bool dark : {true, false}) {
            const Bytes expected = samples::recorded(i, dark);
            Bytes made = cover;
            makeBackdrop(made, dark ? colours.dark : colours.light);
            CHECK_EQ(expected.size(), made.size());
            if (expected.size() != made.size()) continue;
            int byOne = 0, byMore = 0;
            for (std::size_t k = 0; k < made.size(); ++k) {
                const int d = std::abs(int(made[k]) - int(expected[k]));
                if (d == 1) ++byOne;
                if (d > 1) ++byMore;
            }
            CHECK_EQ(byMore, 0);
            CHECK(byOne <= 16);
        }
    }
}

TEST(coversTheBitmap) {
    CHECK(backdropImageRect(256, 256) == Rect{0, 0, 64, 64});
    CHECK(backdropImageRect(128, 64) == Rect{-32, 0, 128, 64});
    CHECK(backdropImageRect(16, 32) == Rect{0, -32, 64, 128});
    CHECK(backdropImageRect(0, 32) == Rect{});
}

TEST(fade) {
    CHECK_EQ(backdropFadeAlpha(0), 1.0);
    CHECK_EQ(backdropFadeAlpha(0.35), 1.0);
    CHECK_NEAR(backdropFadeAlpha(0.675), 0.5, 1e-9);
    CHECK_EQ(backdropFadeAlpha(1.0), 0.0);
    CHECK_EQ(backdropFadeAlpha(1.4), 0.0);
}

TEST(shortBitmapStaysAsItIs) {
    Bytes pixels(kBackdropBytes - 1, 7);
    makeBackdrop(pixels, palette::Scheme{});
    CHECK(pixels == Bytes(kBackdropBytes - 1, 7));
}

// Every pixel is opaque once the platform has filled the bitmap, but alpha 0 must not divide by zero: 0/0 would count
// as white. A clear bitmap gives what an opaque black one gives.
TEST(clearBitmap) {
    const palette::Scheme scheme = palette::paletteFromPixels(nullptr, 0, 0, 0, true).dark;
    Bytes clear(kBackdropBytes, 0), black(kBackdropBytes, 0);
    for (std::size_t i = 3; i < black.size(); i += 4) black[i] = 255;
    makeBackdrop(clear, scheme);
    makeBackdrop(black, scheme);
    CHECK(clear == black);
    CHECK_EQ(clear[3], 0);
    CHECK_EQ(clear[0], 0);
    CHECK_EQ(clear[(32 * 64 + 32) * 4 + 3], 255);
}
