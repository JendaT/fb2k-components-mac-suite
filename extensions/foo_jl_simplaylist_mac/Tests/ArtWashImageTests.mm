//
//  ArtWashImageTests.mm
//  foo_simplaylist_mac
//
//  Album colors on an image (P13 S1, Core/ArtWashImage.h): washFromImage (the palette paletteFromImage gives, bit for
//  bit, and the cells in the cover's own order, a grey cell taking the wash colour), and glowImageOf (made once per
//  appearance, kept on the image, its pixels the cells, top row first). The rules are in core's ArtWashTests.
//
// TEST_FRAMEWORKS: AppKit CoreGraphics

#import <Cocoa/Cocoa.h>
#import "../src/Core/ArtWashImage.h"
#import "TestHarness.h"

#include <cmath>
#include <cstdio>
#include <vector>

using namespace simplaylist::art;
namespace palette = simplaylist::palette;

namespace {

struct Pixel {
    uint8_t r, g, b, a;
};

// side x side straight RGBA8, rows top first, each quadrant its own colour: top-left, top-right, bottom-left,
// bottom-right.
std::vector<uint8_t> quadrants(int side, Pixel tl, Pixel tr, Pixel bl, Pixel br) {
    std::vector<uint8_t> bytes((size_t)side * side * 4);
    for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
            const Pixel p = y < side / 2 ? (x < side / 2 ? tl : tr) : (x < side / 2 ? bl : br);
            uint8_t *q = bytes.data() + ((size_t)y * side + x) * 4;
            q[0] = p.r;
            q[1] = p.g;
            q[2] = p.b;
            q[3] = p.a;
        }
    }
    return bytes;
}

// An opaque sRGB image of straight RGBA8 bytes, rows top first. The caller releases it.
CGImageRef imageOf(const std::vector<uint8_t> &bytes, int width, int height) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CFDataRef data = CFDataCreate(nullptr, bytes.data(), (CFIndex)bytes.size());
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGImageRef image = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)width * 4, srgb,
                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, nullptr, false,
                                     kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CFRelease(data);
    CGColorSpaceRelease(srgb);
    return image;
}

bool sameRGB(palette::Rgba a, palette::Rgba b) {
    return a.r == b.r && a.g == b.g && a.b == b.b;
}

bool nearRGB(palette::Rgba a, palette::Rgba b, double tolerance) {
    return std::fabs(a.r - b.r) <= tolerance && std::fabs(a.g - b.g) <= tolerance && std::fabs(a.b - b.b) <= tolerance;
}

palette::Rgba rgbOf(const GlowCell &c) {
    return palette::Rgba{c.r, c.g, c.b};
}

palette::Rgba rgbOf(const WashColor &c) {
    return palette::Rgba{c.r, c.g, c.b};
}

double hueDistance(double a, double b) {
    const double d = std::fabs(a - b);
    return std::min(d, 360 - d);
}

double startOf(const palette::Scheme &s) {
    return 1 - (1 - s.washTopAlpha) / (1 - s.washFloorAlpha);
}

void testWashFromImage() {
    g_context = "wash from image";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, grey{128, 128, 128, 255};
    std::vector<uint8_t> bytes = quadrants(64, red, green, blue, grey);
    CGImageRef image = imageOf(bytes, 64, 64);
    ArtWash wash;
    CHECK(washFromImage(image, &wash), "a coloured cover has a wash");
    const palette::Palette p = palette::paletteFromImage(image);
    for (int k = 0; k < 2; k++) {
        const bool light = k == 1;
        const WashColor &c = light ? wash.light : wash.dark;
        palette::Scheme s = light ? p.light : p.dark;
        s.washTopAlpha *= 0.72;
        s.washFloorAlpha *= 0.55;
        const palette::SchemeSpec &spec = light ? palette::kLightSpec : palette::kDarkSpec;
        const char *name = light ? "light" : "dark";
        char what[128];
        snprintf(what, sizeof what, "%s: palette hue, reduced top and floor alpha", name);
        CHECK(sameRGB(rgbOf(c), s.wash) && c.topAlpha == s.washTopAlpha && c.floorAlpha == s.washFloorAlpha, what);
        // Cell 0 is the cover's top-left (red), 3 its top-right (green), 12 its bottom-left (blue), 15 its bottom-right.
        double h0 = 0, h3 = 0, h12 = 0, L0 = 0, C0 = 0;
        palette::toOKLCh(rgbOf(c.glow[0]), &L0, &C0, &h0);
        palette::toOKLCh(rgbOf(c.glow[3]), nullptr, nullptr, &h3);
        palette::toOKLCh(rgbOf(c.glow[12]), nullptr, nullptr, &h12);
        double redH = 0, greenH = 0, blueH = 0, redC = 0;
        palette::toOKLCh(palette::Rgba{220 / 255.0, 40 / 255.0, 40 / 255.0}, nullptr, &redC, &redH);
        palette::toOKLCh(palette::Rgba{40 / 255.0, 180 / 255.0, 60 / 255.0}, nullptr, nullptr, &greenH);
        palette::toOKLCh(palette::Rgba{30 / 255.0, 60 / 255.0, 200 / 255.0}, nullptr, nullptr, &blueH);
        snprintf(what, sizeof what, "%s: cells in the cover's order, each at its own hue", name);
        CHECK(hueDistance(h0, redH) < 4 && hueDistance(h3, greenH) < 4 && hueDistance(h12, blueH) < 4, what);
        snprintf(what, sizeof what, "%s: a cell at the wash's L, chroma boosted to the cap", name);
        CHECK(std::fabs(L0 - spec.washL) < 1e-3 &&
                  std::fabs(C0 - std::min(spec.washCap, palette::kWashChromaBoost * redC)) < 2e-3,
              what);
        snprintf(what, sizeof what, "%s: a grey cell takes the wash's colour", name);
        CHECK(sameRGB(rgbOf(c.glow[15]), s.wash) && sameRGB(rgbOf(c.glow[10]), s.wash), what);
        palette::Rgba glow[kGlowCells];
        for (int i = 0; i < kGlowCells; i++) glow[i] = rgbOf(c.glow[i]);
        snprintf(what, sizeof what, "%s: glowAlpha as glowAlphaFor gives, within the start", name);
        CHECK(c.glowAlpha == glowAlphaFor(s, glow, light) && c.glowAlpha > 0 && c.glowAlpha <= startOf(s) + 1e-12, what);
    }
    CGImageRelease(image);

    // A flat cover: every cell the wash's colour, near enough (its one sample against the palette's dominant).
    std::vector<uint8_t> flat = quadrants(32, red, red, red, red);
    CGImageRef flatImage = imageOf(flat, 32, 32);
    ArtWash flatWash;
    CHECK(washFromImage(flatImage, &flatWash), "a flat cover has a wash");
    CHECK(nearRGB(rgbOf(flatWash.dark.glow[5]), rgbOf(flatWash.dark), 0.01) &&
              nearRGB(rgbOf(flatWash.light.glow[5]), rgbOf(flatWash.light), 0.01),
          "a flat cover's cells are its wash's colour");
    CGImageRelease(flatImage);

    ArtWash untouched;
    untouched.dark.topAlpha = 0.5;
    CHECK(!washFromImage(nullptr, &untouched) && untouched.dark.topAlpha == 0.5, "null: none, out untouched");
    std::vector<uint8_t> speck((size_t)64 * 64 * 4, 0);
    CFDataRef data = CFDataCreate(nullptr, speck.data(), (CFIndex)speck.size());
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef clearImage = CGImageCreate(64, 64, 8, 32, 64 * 4, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                                          provider, nullptr, false, kCGRenderingIntentDefault);
    CHECK(!washFromImage(clearImage, &untouched) && untouched.dark.topAlpha == 0.5, "a clear cover: an invalid palette, none");
    CGImageRelease(clearImage);
    CGColorSpaceRelease(srgb);
    CGDataProviderRelease(provider);
    CFRelease(data);
}

void testGlowImage() {
    g_context = "glow image";
    const Pixel red{220, 40, 40, 255}, green{40, 180, 60, 255}, blue{30, 60, 200, 255}, yellow{240, 220, 60, 255};
    std::vector<uint8_t> bytes = quadrants(64, red, green, blue, yellow);
    CGImageRef cg = imageOf(bytes, 64, 64);
    NSImage *image = [[NSImage alloc] initWithCGImage:cg size:NSMakeSize(64, 64)];
    ArtWash wash;
    CHECK(washFromImage(cg, &wash), "the fixture: a wash");
    CGImageRelease(cg);
    CHECK(glowImageOf(image, true) == nullptr, "no wash attached: no image");
    attachWash(image, wash);
    CGImageRef dark = glowImageOf(image, true);
    CGImageRef light = glowImageOf(image, false);
    CHECK(dark && light && dark != light, "one image per appearance");
    CHECK(glowImageOf(image, true) == dark && glowImageOf(image, false) == light, "made once, kept on the image");
    CHECK(glowImageOf(nil, true) == nullptr, "nil: none");
    if (!dark) return;
    CHECK(CGImageGetWidth(dark) == 4 && CGImageGetHeight(dark) == 4, "4 x 4");
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(dark));
    const uint8_t *p = CFDataGetBytePtr(data);
    const size_t row = CGImageGetBytesPerRow(dark);
    bool same = true;
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            const GlowCell &c = wash.dark.glow[y * 4 + x];
            const uint8_t *q = p + (size_t)y * row + (size_t)x * 4;
            same = same && q[0] == (uint8_t)std::lround(c.r * 255) && q[1] == (uint8_t)std::lround(c.g * 255) &&
                   q[2] == (uint8_t)std::lround(c.b * 255);
        }
    }
    CFRelease(data);
    CHECK(same, "its pixels the dark cells, top row first");
}

}  // namespace

int main() {
    @autoreleasepool {
        testWashFromImage();
        testGlowImage();
    }
    TEST_MAIN_END();
}
