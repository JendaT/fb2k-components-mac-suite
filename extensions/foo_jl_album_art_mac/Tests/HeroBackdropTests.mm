//
//  HeroBackdropTests.mm
//  foo_jl_album_art_mac
//
//  The Hero view's backdrop (Core/HeroBackdropImage.h) on synthetic images: its
//  size, every pixel inside the scheme's OKLab band and chroma cap, no halo
//  darker than the base from a dark cover, the baked fade (1 out to r = 0.35,
//  0 from r = 1, never rising), a flat input staying flat, a centred dot
//  spreading symmetrically, a null image and determinism.
//
//  The band check reads each pixel back unpremultiplied. An 8-bit colour
//  premultiplied by a small alpha loses precision, so the 0.005 bound applies
//  to fully opaque pixels and a bound scaled by 1/alpha to the rest of the
//  fade (alpha >= 32), as the design's tolerance assumes opaque pixels.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/ArtPaletteImage.h"
#include "../src/Core/HeroBackdropImage.h"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

using namespace albumart_hero;
namespace pal = jl::palette;

namespace {

CGImageRef solidImage(size_t w, size_t h, double r, double g, double b) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, w * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    CGContextSetRGBFillColor(ctx, r, g, b, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// Four quadrants of strong colours, and a white stripe: plenty of hue, chroma and lightness.
CGImageRef busyImage(size_t side) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, side, side, 8, side * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    const double h = side / 2.0;
    CGContextSetRGBFillColor(ctx, 1, 0, 0, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, h, h));
    CGContextSetRGBFillColor(ctx, 0, 1, 0.2, 1);
    CGContextFillRect(ctx, CGRectMake(h, 0, h, h));
    CGContextSetRGBFillColor(ctx, 0.1, 0.2, 1, 1);
    CGContextFillRect(ctx, CGRectMake(0, h, h, h));
    CGContextSetRGBFillColor(ctx, 1, 0.9, 0, 1);
    CGContextFillRect(ctx, CGRectMake(h, h, h, h));
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(0, h - side / 16.0, side, side / 8.0));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// A black 64x64 image with a white 4x4 square in the middle.
CGImageRef dotImage() {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, 64, 64, 8, 64 * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, 64, 64));
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(30, 30, 4, 4));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// The backdrop's bytes as RGBA8 premultiplied, row 0 at the top.
std::vector<uint8_t> bytesOf(CGImageRef image) {
    const size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    std::vector<uint8_t> out(w * h * 4);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(out.data(), w, h, 8, w * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    CGContextSetBlendMode(ctx, kCGBlendModeCopy);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    CGContextRelease(ctx);
    return out;
}

double radiusOf(int x, int y) { return std::hypot(x + 0.5 - 32, y + 0.5 - 32) / 32; }

pal::Scheme schemeFor(CGImageRef image, bool dark) {
    const pal::Palette p = albumart::paletteFromImage(image);
    return dark ? p.dark : p.light;
}

void testSize() {
    TEST_CONTEXT("size");
    CGImageRef src = busyImage(256);
    CGImageRef b = createHeroBackdrop(src, schemeFor(src, true));
    CHECK_TRUE(b != nullptr, "made");
    if (b) {
        CHECK_EQ(CGImageGetWidth(b), 64, "64 wide");
        CHECK_EQ(CGImageGetHeight(b), 64, "64 tall");
        CGImageRelease(b);
    }
    CHECK_TRUE(createHeroBackdrop(nullptr, schemeFor(src, true)) == nullptr, "a null image gives NULL");
    CGImageRef wide = solidImage(400, 20, 0.3, 0.5, 0.9);
    CGImageRef bw = createHeroBackdrop(wide, schemeFor(wide, false));
    CHECK_TRUE(bw && CGImageGetWidth(bw) == 64 && CGImageGetHeight(bw) == 64, "a wide image fills 64x64");
    if (bw) CGImageRelease(bw);
    CGImageRelease(wide);
    CGImageRelease(src);
}

// Every pixel in the band and under the chroma cap.
void checkBand(CGImageRef src, bool dark, const char* what) {
    const pal::Scheme s = schemeFor(src, dark);
    CGImageRef b = createHeroBackdrop(src, s);
    if (!b) {
        CHECK_TRUE(false, what);
        return;
    }
    const std::vector<uint8_t> px = bytesOf(b);
    int opaque = 0, outOpaque = 0, outFade = 0;
    double worstL = 0, worstC = 0;
    for (int y = 0; y < 64; ++y) {
        for (int x = 0; x < 64; ++x) {
            const uint8_t* p = &px[(size_t(y) * 64 + x) * 4];
            if (p[3] < 32) continue;
            const double a = p[3];
            double L = 0, C = 0;
            pal::toOKLCh(jl::Rgba{p[0] / a, p[1] / a, p[2] / a}, &L, &C, nullptr);
            const double tol = p[3] == 255 ? 0.005 : 0.005 * 255.0 / a;
            const double dL = std::max(s.bandLMin - L, L - s.bandLMax);
            const double dC = C - s.bandChromaMax;
            const bool out = dL > tol || dC > tol;
            if (p[3] == 255) {
                ++opaque;
                if (out) ++outOpaque;
                worstL = std::max(worstL, dL);
                worstC = std::max(worstC, dC);
            } else if (out) {
                ++outFade;
            }
        }
    }
    char label[160];
    snprintf(label, sizeof label, "%s: opaque pixels in the band (worst L %+.4f, C %+.4f)", what, worstL, worstC);
    CHECK_EQ(outOpaque, 0, label);
    snprintf(label, sizeof label, "%s: faded pixels in the band", what);
    CHECK_EQ(outFade, 0, label);
    CHECK_TRUE(opaque > 300, "a full-alpha disc");
    CGImageRelease(b);
}

void testBand() {
    TEST_CONTEXT("band");
    CGImageRef busy = busyImage(256);
    checkBand(busy, true, "busy dark");
    checkBand(busy, false, "busy light");
    CGImageRef white = solidImage(64, 64, 1, 1, 1);
    checkBand(white, true, "white dark");
    checkBand(white, false, "white light");
    CGImageRef black = solidImage(64, 64, 0, 0, 0);
    checkBand(black, true, "black dark");
    checkBand(black, false, "black light");
    CGImageRef vivid = solidImage(64, 64, 0.0, 0.9, 0.95);
    checkBand(vivid, true, "cyan dark");
    checkBand(vivid, false, "cyan light");
    CGImageRelease(vivid);
    CGImageRelease(black);
    CGImageRelease(white);
    CGImageRelease(busy);
}

void testNoHalo() {
    TEST_CONTEXT("no halo");
    const double darks[][3] = {{0, 0, 0}, {0.05, 0.02, 0.1}, {0.1, 0.05, 0.0}, {0.02, 0.06, 0.04}};
    for (const auto& c : darks) {
        CGImageRef src = solidImage(128, 128, c[0], c[1], c[2]);
        const pal::Scheme s = schemeFor(src, true);
        double baseL = 0;
        pal::toOKLCh(s.base, &baseL, nullptr, nullptr);
        CGImageRef b = createHeroBackdrop(src, s);
        const std::vector<uint8_t> px = bytesOf(b);
        int below = 0;
        for (int i = 0; i < 64 * 64; ++i) {
            const uint8_t* p = &px[size_t(i) * 4];
            if (p[3] != 255) continue;
            double L = 0;
            pal::toOKLCh(jl::Rgba{p[0] / 255.0, p[1] / 255.0, p[2] / 255.0}, &L, nullptr, nullptr);
            if (L < baseL - 0.005) ++below;
        }
        CHECK_EQ(below, 0, "a dark cover gives no pixel darker than the base");
        CGImageRelease(b);
        CGImageRelease(src);
    }
}

void testFade() {
    TEST_CONTEXT("fade");
    CHECK_TRUE(jl::album_art::backdropFadeAlpha(0) == 1.0, "1 at the centre");
    CHECK_TRUE(jl::album_art::backdropFadeAlpha(0.35) == 1.0, "1 at 0.35");
    CHECK_TRUE(jl::album_art::backdropFadeAlpha(1.0) == 0.0, "0 at 1");
    CHECK_TRUE(jl::album_art::backdropFadeAlpha(1.4) == 0.0, "0 beyond");
    CHECK_TRUE(std::fabs(jl::album_art::backdropFadeAlpha(0.675) - 0.5) < 1e-9, "half way at the midpoint");
    bool monotone = true;
    for (double r = 0; r < 1.5; r += 0.001) {
        if (jl::album_art::backdropFadeAlpha(r + 0.001) > jl::album_art::backdropFadeAlpha(r) + 1e-12) monotone = false;
    }
    CHECK_TRUE(monotone, "never rises with r");

    CGImageRef src = busyImage(128);
    CGImageRef b = createHeroBackdrop(src, schemeFor(src, true));
    const std::vector<uint8_t> px = bytesOf(b);
    int inner = 0, outer = 0, rises = 0;
    for (int y = 0; y < 64; ++y) {
        for (int x = 0; x < 64; ++x) {
            const double r = radiusOf(x, y);
            const int a = px[(size_t(y) * 64 + x) * 4 + 3];
            if (r <= 0.35 && a != 255) ++inner;
            if (r >= 1.0 && a != 0) ++outer;
        }
    }
    // Along each row from the centre outwards alpha never rises.
    for (int y = 0; y < 64; ++y) {
        for (int x = 32; x < 63; ++x) {
            if (radiusOf(x + 1, y) > radiusOf(x, y) &&
                px[(size_t(y) * 64 + x + 1) * 4 + 3] > px[(size_t(y) * 64 + x) * 4 + 3]) {
                ++rises;
            }
        }
    }
    CHECK_EQ(inner, 0, "alpha 1 out to r = 0.35");
    CHECK_EQ(outer, 0, "alpha 0 from r = 1");
    CHECK_EQ(rises, 0, "alpha never rises outwards");
    CGImageRelease(b);
    CGImageRelease(src);
}

void testFlatAndSymmetric() {
    TEST_CONTEXT("flat and symmetric");
    CGImageRef flat = solidImage(64, 64, 0.8, 0.3, 0.2);
    CGImageRef b = createHeroBackdrop(flat, schemeFor(flat, true));
    const std::vector<uint8_t> px = bytesOf(b);
    const uint8_t* c = &px[(size_t(32) * 64 + 32) * 4];
    int differ = 0;
    for (int y = 0; y < 64; ++y) {
        for (int x = 0; x < 64; ++x) {
            if (radiusOf(x, y) > 0.35) continue;
            const uint8_t* p = &px[(size_t(y) * 64 + x) * 4];
            for (int k = 0; k < 4; ++k) {
                if (std::abs(int(p[k]) - int(c[k])) > 1) {
                    ++differ;
                    break;
                }
            }
        }
    }
    CHECK_EQ(differ, 0, "a flat input stays flat inside the full-alpha disc");
    CGImageRelease(b);
    CGImageRelease(flat);

    CGImageRef dot = dotImage();
    pal::Scheme s = schemeFor(dot, true);
    CGImageRef bd = createHeroBackdrop(dot, s);
    const std::vector<uint8_t> d = bytesOf(bd);
    int asymmetric = 0;
    for (int y = 0; y < 64; ++y) {
        for (int x = 0; x < 64; ++x) {
            const uint8_t* p = &d[(size_t(y) * 64 + x) * 4];
            const uint8_t* mx = &d[(size_t(y) * 64 + (63 - x)) * 4];
            const uint8_t* my = &d[(size_t(63 - y) * 64 + x) * 4];
            const uint8_t* t = &d[(size_t(x) * 64 + y) * 4];
            for (int k = 0; k < 4; ++k) {
                if (std::abs(int(p[k]) - int(mx[k])) > 1 || std::abs(int(p[k]) - int(my[k])) > 1 ||
                    std::abs(int(p[k]) - int(t[k])) > 1) {
                    ++asymmetric;
                    break;
                }
            }
        }
    }
    CHECK_EQ(asymmetric, 0, "a centred dot spreads symmetrically");
    // It spreads: the centre is lighter than a pixel 6 away, which is lighter than one 12 away.
    auto lum = [&](int x, int y) {
        const uint8_t* p = &d[(size_t(y) * 64 + x) * 4];
        return p[3] ? (p[0] + p[1] + p[2]) / double(p[3]) : 0.0;
    };
    CHECK_TRUE(lum(32, 32) > lum(38, 32) && lum(38, 32) > lum(44, 32), "the glow falls off from the dot");
    CGImageRelease(bd);
    CGImageRelease(dot);
}

void testDeterminism() {
    TEST_CONTEXT("determinism");
    CGImageRef src = busyImage(200);
    const pal::Scheme s = schemeFor(src, false);
    CGImageRef a = createHeroBackdrop(src, s);
    CGImageRef b = createHeroBackdrop(src, s);
    const std::vector<uint8_t> pa = bytesOf(a), pb = bytesOf(b);
    CHECK_TRUE(pa == pb, "identical bytes twice give identical output");
    CGImageRelease(a);
    CGImageRelease(b);
    CGImageRelease(src);
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testSize();
        testBand();
        testNoHalo();
        testFade();
        testFlatAndSymmetric();
        testDeterminism();
    }
    return test_summary("HeroBackdropTests");
}
