//
//  ArtPaletteTests.mm
//  foo_simplaylist_mac
//
//  The port of Album Art's Tests/ArtPaletteTests.mm (foo_jl_album_art_mac) for SimPlaylist's copy of
//  Core/ArtPalette.h (P13 S1, D398): synthetic images drawn in code (solid colours, two-colour splits, greys,
//  near-black and near-white, small colour areas, borders, transparency, straight against premultiplied input, a 1x1,
//  wide and large images that are box-averaged, a null image), then the colour maths, the scheme constants, both
//  contrast rules across a sweep of inputs, determinism and the drift table.
//
//  Everything below the shim is Album Art's file as it is, but for the namespace, so a difference between the two tests
//  is a difference between the copies. The drift table is pasted unchanged: if a row fails here, the two headers no
//  longer agree. The shim maps Album Art's harness (CHECK_TRUE, TEST_CONTEXT, test_summary) onto this one's.
//
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//
// TEST_FRAMEWORKS: CoreGraphics

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "TestHarness.h"
#include "../src/Core/ArtPalette.h"

// Album Art's harness, on this one's.
#define CHECK_TRUE(cond, what) CHECK(cond, what)
#define TEST_CONTEXT(name) (g_context = (name))

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

using namespace simplaylist::palette;

namespace {

// ---------------------------------------------------------------------------
// Synthetic images

uint8_t byteOf(double c) { return static_cast<uint8_t>(std::lround(std::min(1.0, std::max(0.0, c)) * 255.0)); }

RGB rgb8(int r, int g, int b) { return RGB{r / 255.0, g / 255.0, b / 255.0}; }

// Straight RGBA8, rows packed.
struct Pixels {
    int width = 0, height = 0;
    std::vector<uint8_t> rgba;

    Pixels(int w, int h, RGB fill, uint8_t alpha = 255) : width(w), height(h), rgba(size_t(w) * h * 4) {
        rect(0, 0, w, h, fill, alpha);
    }
    size_t bytesPerRow() const { return size_t(width) * 4; }
    void set(int x, int y, RGB c, uint8_t alpha = 255) {
        uint8_t *p = &rgba[(size_t(y) * width + x) * 4];
        p[0] = byteOf(c.r);
        p[1] = byteOf(c.g);
        p[2] = byteOf(c.b);
        p[3] = alpha;
    }
    void rect(int x0, int y0, int w, int h, RGB c, uint8_t alpha = 255) {
        for (int y = y0; y < y0 + h; ++y) {
            for (int x = x0; x < x0 + w; ++x) set(x, y, c, alpha);
        }
    }
    // The same pixels premultiplied, rounded to nearest.
    std::vector<uint8_t> premultiplied() const {
        std::vector<uint8_t> out(rgba.size());
        for (size_t i = 0; i < rgba.size(); i += 4) {
            const unsigned a = rgba[i + 3];
            for (int k = 0; k < 3; ++k) out[i + k] = static_cast<uint8_t>((rgba[i + k] * a + 127) / 255);
            out[i + 3] = static_cast<uint8_t>(a);
        }
        return out;
    }
};

Palette fromPixels(const Pixels &p) { return paletteFromPixels(p.rgba.data(), p.width, p.height, p.bytesPerRow(), false); }

Palette fromPremultiplied(const Pixels &p) {
    const std::vector<uint8_t> pm = p.premultiplied();
    return paletteFromPixels(pm.data(), p.width, p.height, p.bytesPerRow(), true);
}

// A CGImage in sRGB holding the pixels, straight (kCGImageAlphaLast) or premultiplied.
CGImageRef createImage(const Pixels &p, bool premultipliedImage) {
    const std::vector<uint8_t> bytes = premultipliedImage ? p.premultiplied() : p.rgba;
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes.data(), CFIndex(bytes.size()));
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGBitmapInfo info = static_cast<CGBitmapInfo>(premultipliedImage ? kCGImageAlphaPremultipliedLast : kCGImageAlphaLast);
    CGImageRef image = CGImageCreate(size_t(p.width), size_t(p.height), 8, 32, p.bytesPerRow(), srgb, info, provider, nullptr,
                                     false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(srgb);
    CGDataProviderRelease(provider);
    CFRelease(data);
    return image;
}

Palette fromImage(const Pixels &p, bool premultipliedImage = true) {
    CGImageRef image = createImage(p, premultipliedImage);
    const Palette palette = paletteFromImage(image);
    CGImageRelease(image);
    return palette;
}

// ---------------------------------------------------------------------------
// Checks on colours and palettes

double lightnessOf(RGB c) {
    double L = 0;
    toOKLCh(c, &L, nullptr, nullptr);
    return L;
}

double chromaOf(RGB c) {
    double C = 0;
    toOKLCh(c, nullptr, &C, nullptr);
    return C;
}

double hueOf(RGB c) {
    double h = 0;
    toOKLCh(c, nullptr, nullptr, &h);
    return h;
}

double hueDistance(double a, double b) {
    const double d = std::fabs(a - b);
    return std::min(d, 360.0 - d);
}

bool near(double a, double b, double tolerance) { return std::fabs(a - b) <= tolerance; }

bool nearRGB(RGB a, RGB b, double tolerance) {
    return near(a.r, b.r, tolerance) && near(a.g, b.g, tolerance) && near(a.b, b.b, tolerance);
}

bool sameRGB(RGB a, RGB b) { return a.r == b.r && a.g == b.g && a.b == b.b; }

bool isGrey(RGB c) { return near(c.r, c.g, 1e-6) && near(c.g, c.b, 1e-6); }

bool inUnit(RGB c) { return c.r >= 0 && c.r <= 1 && c.g >= 0 && c.g <= 1 && c.b >= 0 && c.b <= 1; }

bool sameScheme(const Scheme &a, const Scheme &b) {
    return sameRGB(a.base, b.base) && sameRGB(a.text, b.text) && sameRGB(a.secondaryText, b.secondaryText) &&
           a.bandLMin == b.bandLMin && a.bandLMax == b.bandLMax && a.bandChromaMax == b.bandChromaMax &&
           sameRGB(a.wash, b.wash) && a.washTopAlpha == b.washTopAlpha && a.washFloorAlpha == b.washFloorAlpha;
}

bool samePalette(const Palette &a, const Palette &b) {
    return a.valid == b.valid && a.vivid == b.vivid && sameRGB(a.dominant, b.dominant) && sameScheme(a.dark, b.dark) &&
           sameScheme(a.light, b.light);
}

bool nearScheme(const Scheme &a, const Scheme &b, double t) {
    return nearRGB(a.base, b.base, t) && nearRGB(a.text, b.text, t) && nearRGB(a.secondaryText, b.secondaryText, t) &&
           nearRGB(a.wash, b.wash, t) && near(a.washTopAlpha, b.washTopAlpha, 1e-9);
}

bool nearPalette(const Palette &a, const Palette &b, double t) {
    return a.valid == b.valid && a.vivid == b.vivid && nearRGB(a.dominant, b.dominant, t) &&
           nearScheme(a.dark, b.dark, t) && nearScheme(a.light, b.light, t);
}

bool schemeInUnit(const Scheme &s) {
    return inUnit(s.base) && inUnit(s.text) && inUnit(s.secondaryText) && inUnit(s.wash) && s.bandLMin >= 0 &&
           s.bandLMax <= 1 && s.bandLMin <= s.bandLMax && s.bandChromaMax >= 0 && s.washTopAlpha >= 0 &&
           s.washTopAlpha <= 1 && s.washFloorAlpha >= 0 && s.washFloorAlpha <= s.washTopAlpha;
}

bool schemesGrey(const Palette &p) {
    for (const Scheme *s : {&p.dark, &p.light}) {
        if (!isGrey(s->base) || !isGrey(s->text) || !isGrey(s->secondaryText) || !isGrey(s->wash)) return false;
    }
    return true;
}

// Every palette a test makes passes through here: all of it lies in 0..1.
int g_rangeChecked = 0;
Palette checked(const Palette &p, const char *what) {
    ++g_rangeChecked;
    CHECK_TRUE(inUnit(p.dominant) && schemeInUnit(p.dark) && schemeInUnit(p.light), what);
    return p;
}

void checkVivid(const Palette &p, double expectedHue, const char *what) {
    char label[160];
    snprintf(label, sizeof label, "%s: valid and vivid", what);
    CHECK_TRUE(p.valid && p.vivid, label);
    snprintf(label, sizeof label, "%s: hue %.1f within 8 degrees of %.1f", what, hueOf(p.dominant), expectedHue);
    CHECK_TRUE(hueDistance(hueOf(p.dominant), expectedHue) <= 8.0, label);
}

void checkNeutral(const Palette &p, const char *what) {
    char label[160];
    snprintf(label, sizeof label, "%s: valid and neutral", what);
    CHECK_TRUE(p.valid && !p.vivid, label);
    snprintf(label, sizeof label, "%s: dominant chroma at most 0.015", what);
    CHECK_TRUE(chromaOf(p.dominant) <= 0.015 + 1e-6, label);
    snprintf(label, sizeof label, "%s: grey schemes", what);
    CHECK_TRUE(schemesGrey(p), label);
}

// ---------------------------------------------------------------------------

void testColourMath() {
    TEST_CONTEXT("colour maths");
    const RGB black{0, 0, 0}, white{1, 1, 1};
    CHECK_TRUE(near(relativeLuminance(white), 1.0, 1e-12), "white luminance 1");
    CHECK_TRUE(relativeLuminance(black) == 0.0, "black luminance 0");
    CHECK_TRUE(near(relativeLuminance(RGB{0.5, 0.5, 0.5}), 0.21404, 1e-4), "mid grey luminance (sRGB curve)");
    CHECK_TRUE(near(relativeLuminance(RGB{1, 0, 0}), 0.2126, 1e-12), "red luminance is its weight");
    CHECK_TRUE(near(contrastRatio(black, white), 21.0, 1e-9), "black on white 21:1");
    CHECK_TRUE(contrastRatio(white, black) == contrastRatio(black, white), "contrast either order");
    CHECK_TRUE(contrastRatio(RGB{0.3, 0.6, 0.2}, RGB{0.3, 0.6, 0.2}) == 1.0, "a colour on itself 1:1");

    CHECK_TRUE(sameRGB(over(white, 1.0, black), white), "over at 1 is the top");
    CHECK_TRUE(sameRGB(over(white, 0.0, black), black), "over at 0 is the bottom");
    CHECK_TRUE(nearRGB(over(white, 0.25, black), RGB{0.25, 0.25, 0.25}, 1e-12), "over mixes sRGB components");
    CHECK_TRUE(sameRGB(over(white, 1.5, black), white) && sameRGB(over(white, -1, black), black), "over clamps alpha");

    double L = 0, C = 0, h = 0;
    toOKLCh(white, &L, &C, &h);
    CHECK_TRUE(near(L, 1.0, 1e-6) && C < 1e-6, "white is L 1, C 0");
    toOKLCh(black, &L, &C, &h);
    CHECK_TRUE(near(L, 0.0, 1e-9) && C < 1e-9, "black is L 0, C 0");
    toOKLCh(RGB{1, 0, 0}, &L, &C, &h);
    CHECK_TRUE(near(L, 0.62796, 1e-4) && near(C, 0.25768, 1e-4) && near(h, 29.234, 0.01), "sRGB red in OKLCh");
    toOKLCh(RGB{0, 0, 1}, &L, &C, &h);
    CHECK_TRUE(near(L, 0.45201, 1e-4) && near(h, 264.05, 0.05), "sRGB blue in OKLCh");
    toOKLCh(RGB{0.2, 0.7, 0.4}, nullptr, nullptr, nullptr);  // every output may be null

    // In gamut, fromOKLCh inverts toOKLCh
    const RGB samples[] = {{0.9, 0.1, 0.2}, {0.1, 0.5, 0.5}, {0.25, 0.25, 0.8}, {0.95, 0.9, 0.6}, {0.5, 0.5, 0.5}, {0.02, 0.03, 0.01}};
    bool roundTrips = true;
    for (const RGB &c : samples) {
        toOKLCh(c, &L, &C, &h);
        roundTrips = roundTrips && nearRGB(fromOKLCh(L, C, h), c, 1e-6);
    }
    CHECK_TRUE(roundTrips, "fromOKLCh inverts toOKLCh in gamut");

    // Out of gamut, chroma shrinks at the same L and hue until it fits
    bool mapped = true;
    for (int hue = 0; hue < 360; hue += 15) {
        for (double l : {0.2, 0.5, 0.8, 0.95}) {
            const RGB c = fromOKLCh(l, 0.5, hue);
            double l2 = 0, c2 = 0, h2 = 0;
            toOKLCh(c, &l2, &c2, &h2);
            mapped = mapped && inUnit(c) && near(l2, l, 2e-4) && c2 < 0.5 && hueDistance(h2, hue) < 0.5;
        }
    }
    CHECK_TRUE(mapped, "gamut mapping keeps L and hue, lowers chroma, stays in 0..1");
    CHECK_TRUE(isGrey(fromOKLCh(0.6, 0, 123)), "chroma 0 is grey at any hue");
    CHECK_TRUE(sameRGB(fromOKLCh(1.4, 0, 0), fromOKLCh(1.0, 0, 0)) && nearRGB(fromOKLCh(-1, 0.1, 0), black, 1e-3),
               "L is clamped to 0..1");
    CHECK_TRUE(isGrey(fromOKLCh(0.5, -0.2, 40)), "negative chroma is 0");
}

void testSolidColours() {
    TEST_CONTEXT("solid colours");
    const struct {
        const char *name;
        RGB colour;
    } solids[] = {{"red", rgb8(230, 40, 40)}, {"teal", rgb8(0, 128, 128)}, {"dark blue", rgb8(20, 30, 110)},
                  {"pale yellow", rgb8(250, 235, 150)}};
    for (const auto &s : solids) {
        const Pixels image(64, 64, s.colour);
        char what[96];
        snprintf(what, sizeof what, "%s, image", s.name);
        const Palette p = checked(fromImage(image), what);
        checkVivid(p, hueOf(s.colour), what);
        snprintf(what, sizeof what, "%s, pixels", s.name);
        const Palette q = checked(fromPixels(Pixels(32, 32, s.colour)), what);
        checkVivid(q, hueOf(s.colour), what);
        snprintf(what, sizeof what, "%s, pixels: the dominant is the colour", s.name);
        CHECK_TRUE(nearRGB(q.dominant, s.colour, 1e-6), what);
    }
}

void testNeutral() {
    TEST_CONTEXT("neutral");
    Pixels ramp(32, 32, RGB{});
    for (int x = 0; x < 32; ++x) ramp.rect(x, 0, 1, 32, RGB{x / 31.0, x / 31.0, x / 31.0});
    checkNeutral(checked(fromImage(ramp), "grey ramp, image"), "grey ramp, image");
    checkNeutral(checked(fromPixels(ramp), "grey ramp, pixels"), "grey ramp, pixels");

    const struct {
        const char *name;
        RGB colour;
    } flats[] = {{"black", RGB{0, 0, 0}},
                 {"white", RGB{1, 1, 1}},
                 {"near-black", rgb8(8, 6, 12)},
                 {"near-white", rgb8(247, 248, 250)},
                 {"mid grey", rgb8(128, 128, 128)}};
    for (const auto &f : flats) {
        const Palette p = checked(fromImage(Pixels(48, 48, f.colour)), f.name);
        checkNeutral(p, f.name);
        char what[96];
        snprintf(what, sizeof what, "%s: the dominant keeps its lightness", f.name);
        CHECK_TRUE(near(lightnessOf(p.dominant), lightnessOf(f.colour), 0.01), what);
    }

    // A faint tint stays neutral, its chroma scaled down to 0.015 at the same hue
    const RGB beige = rgb8(200, 190, 175);  // C about 0.024, under the chromatic 0.04
    const Palette p = checked(fromPixels(Pixels(32, 32, beige)), "beige");
    CHECK_TRUE(p.valid && !p.vivid, "beige is neutral");
    CHECK_TRUE(near(chromaOf(p.dominant), 0.015, 1e-4), "beige: dominant chroma scaled to 0.015");
    CHECK_TRUE(hueDistance(hueOf(p.dominant), hueOf(beige)) < 0.5, "beige: dominant keeps the hue");
    CHECK_TRUE(near(lightnessOf(p.dominant), lightnessOf(beige), 1e-4), "beige: dominant keeps the lightness");
    CHECK_TRUE(schemesGrey(p), "beige: grey schemes all the same");
}

void testSmallColourAreas() {
    TEST_CONTEXT("small colour areas");
    const RGB grey = rgb8(128, 128, 128), red = rgb8(220, 30, 30);

    // Exact counts on 32x32 pixels: 1024 samples, vivid from 103 chromatic
    Pixels twelve(32, 32, grey);
    twelve.rect(4, 4, 12, 11, red);  // 132 = 12.9%
    checkVivid(checked(fromPixels(twelve), "12% red, pixels"), hueOf(red), "12% red, pixels");
    Pixels five(32, 32, grey);
    five.rect(4, 4, 8, 6, red);  // 48 = 4.7%
    CHECK_TRUE(checked(fromPixels(five), "5% red, pixels").vivid == false, "5% red, pixels: neutral");
    Pixels edge(32, 32, grey);
    edge.rect(0, 0, 32, 3, red);
    edge.rect(0, 3, 7, 1, red);  // 103 of 1024: exactly 10%, rounded up
    CHECK_TRUE(checked(fromPixels(edge), "103 red").vivid, "103 of 1024 red samples is vivid");
    edge.set(6, 3, grey);  // 102
    CHECK_TRUE(!checked(fromPixels(edge), "102 red").vivid, "102 of 1024 red samples is neutral");

    // Through Core Graphics' resampling
    Pixels bigTwelve(100, 100, grey);
    bigTwelve.rect(10, 20, 40, 30, red);  // 12%
    checkVivid(checked(fromImage(bigTwelve), "12% red, image"), hueOf(red), "12% red, image");
    Pixels bigFive(100, 100, grey);
    bigFive.rect(10, 20, 25, 20, red);  // 5%
    const Palette p = checked(fromImage(bigFive), "5% red, image");
    CHECK_TRUE(p.valid && !p.vivid, "5% red, image: neutral");
}

// 60% of the cells in one hue, 40% in another of the same lightness and chroma, spread evenly.
Pixels checkerboard(int side, int cell, RGB major, RGB minor) {
    Pixels p(side, side, minor);
    for (int cy = 0; cy < side / cell; ++cy) {
        for (int cx = 0; cx < side / cell; ++cx) {
            if ((cx + 2 * cy) % 5 < 3) p.rect(cx * cell, cy * cell, cell, cell, major);
        }
    }
    return p;
}

void testTwoColours() {
    TEST_CONTEXT("two colours");
    const RGB orange = fromOKLCh(0.65, 0.14, 50), blue = fromOKLCh(0.65, 0.14, 250);
    checkVivid(checked(fromPixels(checkerboard(40, 4, orange, blue)), "60/40, pixels"), 50, "60/40 orange, pixels");
    checkVivid(checked(fromPixels(checkerboard(40, 4, blue, orange)), "40/60, pixels"), 250, "60/40 blue, pixels");
    checkVivid(checked(fromImage(checkerboard(160, 16, orange, blue)), "60/40, image"), 50, "60/40 orange, image");

    // A white border: 70% white, 30% blue. White has no hue, so the blue wins
    const RGB strongBlue = rgb8(40, 90, 220);
    Pixels framed(100, 100, RGB{1, 1, 1});
    framed.rect(0, 70, 100, 30, strongBlue);
    checkVivid(checked(fromImage(framed), "white border, image"), hueOf(strongBlue), "70% white, 30% blue, image");
    checkVivid(checked(fromPixels(framed), "white border, pixels"), hueOf(strongBlue), "70% white, 30% blue, pixels");

    // Two hues side by side in halves: the neighbours of the winning bin hold nothing of the other
    Pixels halves(32, 32, orange);
    halves.rect(16, 0, 16, 32, blue);
    const Palette p = checked(fromPixels(halves), "halves");
    CHECK_TRUE(p.vivid, "halves: vivid");
    CHECK_TRUE(hueDistance(hueOf(p.dominant), 50) < 1.0 || hueDistance(hueOf(p.dominant), 250) < 1.0,
               "halves: the dominant is one of the two, not a mix");
}

void testTransparency() {
    TEST_CONTEXT("transparency");
    const RGB red = rgb8(220, 30, 30), blue = rgb8(40, 90, 220);

    Pixels half(64, 64, blue);
    half.rect(0, 0, 32, 64, red, 77);  // 30% alpha: dropped
    checkVivid(checked(fromImage(half), "half transparent red, image"), hueOf(blue), "transparent red, opaque blue, image");
    checkVivid(checked(fromImage(half, false), "straight image"), hueOf(blue), "the same as a straight-alpha image");
    checkVivid(checked(fromPixels(half), "half transparent red, pixels"), hueOf(blue), "transparent red, opaque blue, pixels");

    // The threshold on 32x32 pixels: alpha 128 is kept, 127 is dropped
    Pixels threshold(32, 32, blue);
    threshold.rect(0, 0, 32, 20, red, 128);
    CHECK_TRUE(hueDistance(hueOf(checked(fromPixels(threshold), "alpha 128").dominant), hueOf(red)) < 1.0,
               "alpha 128 is kept");
    threshold.rect(0, 0, 32, 20, red, 127);
    CHECK_TRUE(hueDistance(hueOf(checked(fromPixels(threshold), "alpha 127").dominant), hueOf(blue)) < 1.0,
               "alpha 127 is dropped");

    // Kept samples are unpremultiplied: a half-transparent colour keeps its own value
    const Palette pm = checked(fromPremultiplied(Pixels(32, 32, rgb8(200, 100, 50), 160)), "alpha 160");
    CHECK_TRUE(nearRGB(pm.dominant, rgb8(200, 100, 50), 0.004), "a premultiplied colour is unpremultiplied");

    const Pixels clear(64, 64, red, 0);
    const Palette none = checked(fromImage(clear), "fully transparent, image");
    CHECK_TRUE(!none.valid && !none.vivid, "fully transparent image is invalid");
    CHECK_TRUE(!checked(fromPixels(clear), "fully transparent, pixels").valid, "fully transparent pixels are invalid");

    // Fewer than 16 opaque samples
    Pixels fifteen(32, 32, red, 0);
    fifteen.rect(0, 0, 15, 1, blue);
    CHECK_TRUE(!checked(fromPixels(fifteen), "15 opaque").valid, "15 opaque samples: invalid");
    fifteen.set(15, 0, blue);
    const Palette sixteen = checked(fromPixels(fifteen), "16 opaque");
    CHECK_TRUE(sixteen.valid && sixteen.vivid, "16 opaque samples: valid");
}

void testPremultipliedMatchesStraight() {
    TEST_CONTEXT("premultiplied and straight");
    Pixels mixed(48, 40, rgb8(30, 140, 90));
    mixed.rect(0, 0, 24, 20, rgb8(200, 60, 120), 200);
    mixed.rect(24, 0, 24, 20, rgb8(240, 200, 40), 160);
    mixed.rect(0, 20, 24, 20, rgb8(90, 90, 230), 230);
    mixed.rect(10, 10, 4, 4, rgb8(255, 255, 255), 40);
    const Palette straight = checked(fromPixels(mixed), "straight");
    const Palette pm = checked(fromPremultiplied(mixed), "premultiplied");
    CHECK_TRUE(nearPalette(straight, pm, 0.004), "premultiplied and straight pixels give the same palette");
    const Palette imagePM = checked(fromImage(mixed, true), "premultiplied image");
    const Palette imageStraight = checked(fromImage(mixed, false), "straight image");
    CHECK_TRUE(nearPalette(imagePM, imageStraight, 0.004), "premultiplied and straight images give the same palette");

    const Pixels opaque(32, 32, rgb8(200, 60, 120));
    CHECK_TRUE(samePalette(fromPixels(opaque), fromPremultiplied(opaque)), "opaque: identical either way");
}

void checkInvalid(const Palette &p, const char *what) {
    char label[160];
    snprintf(label, sizeof label, "%s: invalid, not vivid, grey dominant", what);
    CHECK_TRUE(!p.valid && !p.vivid && sameRGB(p.dominant, RGB{0.5, 0.5, 0.5}), label);
    snprintf(label, sizeof label, "%s: grey schemes, filled", what);
    CHECK_TRUE(schemesGrey(p) && p.dark.washTopAlpha > 0 && p.light.washTopAlpha > 0 &&
                   lightnessOf(p.dark.base) < lightnessOf(p.dark.text) &&
                   lightnessOf(p.light.base) > lightnessOf(p.light.text),
               label);
}

void testInvalidAndTiny() {
    TEST_CONTEXT("invalid and tiny");
    checkInvalid(checked(paletteFromImage(nullptr), "null image"), "null image");
    const Pixels red(32, 32, rgb8(220, 30, 30));
    checkInvalid(checked(paletteFromPixels(nullptr, 32, 32, 128, false), "null pixels"), "null pixels");
    checkInvalid(checked(paletteFromPixels(red.rgba.data(), 0, 32, 128, false), "zero width"), "zero width");
    checkInvalid(checked(paletteFromPixels(red.rgba.data(), 32, -1, 128, false), "negative height"), "negative height");
    checkInvalid(checked(paletteFromPixels(red.rgba.data(), 32, 32, 127, false), "short rows"), "rows shorter than the width");

    // A 1x1: one sample as pixels, a filled 32x32 sample once drawn
    const Pixels one(1, 1, rgb8(220, 30, 30));
    checkInvalid(checked(fromPixels(one), "1x1 pixels"), "1x1 pixels (one sample)");
    checkVivid(checked(fromImage(one), "1x1 image"), hueOf(rgb8(220, 30, 30)), "1x1 image");
    const Pixels four(4, 4, rgb8(220, 30, 30));
    checkVivid(checked(fromPixels(four), "4x4 pixels"), hueOf(rgb8(220, 30, 30)), "4x4 pixels (16 samples)");

    // Padding at the end of each row is skipped
    Pixels padded(20, 20, rgb8(40, 90, 220));
    std::vector<uint8_t> rows(20 * 96, 0xEE);
    for (int y = 0; y < 20; ++y) std::memcpy(&rows[y * 96], &padded.rgba[y * 80], 80);
    CHECK_TRUE(samePalette(paletteFromPixels(rows.data(), 20, 20, 96, false), fromPixels(padded)),
               "row padding is never read as pixels");
}

void testLargeImages() {
    TEST_CONTEXT("large images");
    const RGB orange = fromOKLCh(0.65, 0.14, 50), blue = fromOKLCh(0.65, 0.14, 250);

    // 4000x10: blocks of 125x1, 32x10 samples
    Pixels wide(4000, 10, blue);
    wide.rect(0, 0, 2400, 10, orange);
    checkVivid(checked(fromPixels(wide), "4000x10 pixels"), 50, "4000x10 pixels");
    checkVivid(checked(fromImage(wide), "4000x10 image"), 50, "4000x10 image");

    // 1000x1000 two-colour split: blocks of 32, the last one partial
    Pixels big(1000, 1000, orange);
    big.rect(0, 600, 1000, 400, blue);
    checkVivid(checked(fromPixels(big), "1000x1000 pixels"), 50, "1000x1000 pixels");
    checkVivid(checked(fromImage(big), "1000x1000 image"), 50, "1000x1000 image");

    // Box averaging, not point sampling: 64x64 in alternate red and blue columns averages to purple
    Pixels stripes(64, 64, RGB{0, 0, 1});
    for (int x = 0; x < 64; x += 2) stripes.rect(x, 0, 1, 64, RGB{1, 0, 0});
    const Palette p = checked(fromPixels(stripes), "stripes");
    CHECK_TRUE(p.vivid && nearRGB(p.dominant, RGB{127.5 / 255.0, 0, 127.5 / 255.0}, 1e-6),
               "64x64 stripes box-average to purple");

    // 33 wide: blocks of 2, the last column alone. Its own colour counts as a full sample
    Pixels odd(33, 32, RGB{0.5, 0.5, 0.5});
    odd.rect(32, 0, 1, 32, RGB{1, 0, 0});  // 32 of 17 x 32 samples: under 10%
    CHECK_TRUE(!checked(fromPixels(odd), "33 wide").vivid, "a partial last block is one sample, not a weight");
    odd.rect(30, 0, 3, 32, RGB{1, 0, 0});  // the last two blocks: 64 of 544 = 11.8%
    CHECK_TRUE(checked(fromPixels(odd), "33 wide, two").vivid, "partial blocks count as samples");
}

void testDeterminism() {
    TEST_CONTEXT("determinism");
    Pixels picture(80, 60, rgb8(30, 40, 50));
    for (int y = 0; y < 60; ++y) {
        for (int x = 0; x < 80; ++x) {
            picture.set(x, y, RGB{x / 79.0, 0.5 + 0.4 * std::sin(x * 0.3) * std::cos(y * 0.2), y / 59.0},
                        uint8_t(120 + (x * 7 + y * 3) % 136));
        }
    }
    CHECK_TRUE(samePalette(fromPixels(picture), fromPixels(picture)), "pixels twice: bit-identical");
    CHECK_TRUE(samePalette(fromPremultiplied(picture), fromPremultiplied(picture)), "premultiplied twice: bit-identical");
    CHECK_TRUE(samePalette(fromImage(picture), fromImage(picture)), "image twice: bit-identical");
    CHECK_TRUE(checked(fromPixels(picture), "picture").valid, "the picture is valid");
}

void testSchemes() {
    TEST_CONTEXT("schemes");
    const Palette vivid = checked(fromPixels(Pixels(32, 32, rgb8(40, 90, 220))), "blue");
    const Palette grey = checked(fromPixels(Pixels(32, 32, rgb8(128, 128, 128))), "grey");
    for (const Palette *p : {&vivid, &grey}) {
        const char *name = p == &vivid ? "vivid" : "neutral";
        char what[128];
        snprintf(what, sizeof what, "%s: dark band runs from the base's L 0.20 to 0.40, chroma 0.10", name);
        CHECK_TRUE(p->dark.bandLMin == 0.20 && p->dark.bandLMax == 0.40 && p->dark.bandChromaMax == 0.10 &&
                       near(lightnessOf(p->dark.base), p->dark.bandLMin, 1e-4),
                   what);
        snprintf(what, sizeof what, "%s: light band runs from 0.84 to the base's L 0.955, chroma 0.06", name);
        CHECK_TRUE(p->light.bandLMin == 0.84 && p->light.bandLMax == 0.955 && p->light.bandChromaMax == 0.06 &&
                       near(lightnessOf(p->light.base), p->light.bandLMax, 1e-4),
                   what);
        snprintf(what, sizeof what, "%s: text and secondary lightness as the table says", name);
        CHECK_TRUE(near(lightnessOf(p->dark.text), 0.98, 1e-4) && near(lightnessOf(p->dark.secondaryText), 0.82, 1e-4) &&
                       near(lightnessOf(p->light.text), 0.22, 1e-4) &&
                       near(lightnessOf(p->light.secondaryText), 0.40, 1e-4),
                   what);
        snprintf(what, sizeof what, "%s: wash lightness 0.45 dark, 0.74 light", name);
        CHECK_TRUE(near(lightnessOf(p->dark.wash), 0.45, 1e-4) && near(lightnessOf(p->light.wash), 0.74, 1e-4), what);
        snprintf(what, sizeof what, "%s: wash floor is 0.6 of its top", name);
        CHECK_TRUE(near(p->dark.washFloorAlpha, 0.6 * p->dark.washTopAlpha, 1e-12) &&
                       near(p->light.washFloorAlpha, 0.6 * p->light.washTopAlpha, 1e-12),
                   what);
    }
    // A strongly coloured cover reaches every chroma cap at its own hue, or as much of it as sRGB holds
    // there (at L 0.955 and 0.98 blue holds only about 0.021 and 0.009)
    const double h = hueOf(vivid.dominant);
    auto atCap = [h](RGB c, double L, double cap) {
        return near(chromaOf(c), std::min(cap, chromaOf(fromOKLCh(L, 1.0, h))), 2e-4);
    };
    CHECK_TRUE(atCap(vivid.dark.base, 0.20, 0.04) && atCap(vivid.dark.text, 0.98, 0.01) &&
                   atCap(vivid.dark.secondaryText, 0.82, 0.03) && atCap(vivid.dark.wash, 0.45, 0.16),
               "vivid: dark chroma caps");
    CHECK_TRUE(atCap(vivid.light.base, 0.955, 0.03) && atCap(vivid.light.text, 0.22, 0.03) &&
                   atCap(vivid.light.secondaryText, 0.40, 0.04) && atCap(vivid.light.wash, 0.74, 0.14),
               "vivid: light chroma caps");
    CHECK_TRUE(chromaOf(vivid.light.base) < 0.03 - 1e-3, "vivid blue: the light base is gamut-mapped below its cap");
    CHECK_TRUE(hueDistance(hueOf(vivid.dark.base), h) < 0.5 && hueDistance(hueOf(vivid.light.wash), h) < 0.5,
               "vivid: schemes at the dominant's hue");
    // Blue's dark wash stops where the wash rule does, under its cap of 0.45; the light one reaches its cap of 0.30
    CHECK_TRUE(vivid.dark.washTopAlpha == 0.40 && !detail::washReadable(vivid.dark.wash, 0.41, false) &&
                   vivid.light.washTopAlpha == 0.30,
               "vivid: dark wash where the rule stops it, light at its cap");
    CHECK_TRUE(grey.dark.washTopAlpha == 0.19 && grey.light.washTopAlpha == 0.15, "neutral: wash halved");
    CHECK_TRUE(schemesGrey(grey), "neutral: grey schemes");

    // A weakly coloured cover scales its scheme chroma with the dominant's, the wash's boosted by 1.8
    const RGB muted = fromOKLCh(0.6, 0.05, 140);
    const Palette m = checked(fromPixels(Pixels(32, 32, muted)), "muted");
    CHECK_TRUE(m.vivid && near(chromaOf(m.dark.base), 0.35 * chromaOf(m.dominant), 3e-4) &&
                   near(chromaOf(m.light.wash), 1.8 * chromaOf(m.dominant), 3e-4) &&
                   near(chromaOf(m.dark.wash), 1.8 * chromaOf(m.dominant), 3e-4),
               "muted: scheme chroma follows the dominant's");
}

// ---------------------------------------------------------------------------
// Contrast sweep

struct Lumas {
    std::vector<double> y;
    void add(RGB c) { y.push_back(relativeLuminance(c)); }
};

double worstAgainst(RGB text, const std::vector<double> &backgrounds) {
    const double yt = relativeLuminance(text);
    double worst = 99;
    for (double yb : backgrounds) worst = std::min(worst, (std::max(yt, yb) + 0.05) / (std::min(yt, yb) + 0.05));
    return worst;
}

// Everything that can sit behind hero text, built from the rule in the header comment with more
// samples than the header takes: grey, half the cap and the cap at both edges, mixes from every hue.
std::vector<double> heroBackgroundLumas(const Scheme &s, bool light) {
    std::vector<RGB> colours;
    colours.push_back(s.base);
    for (double L : {s.bandLMin, s.bandLMax}) {
        for (int h = 0; h < 360; h += 5) {
            for (double C : {0.0, 0.5 * s.bandChromaMax, s.bandChromaMax}) {
                const RGB c = fromOKLCh(L, C, h);
                colours.push_back(c);
                for (double t : {0.25, 0.5, 0.75}) colours.push_back(over(c, t, s.base));
            }
            const RGB a = fromOKLCh(L, s.bandChromaMax, h), b = fromOKLCh(L, s.bandChromaMax, h + 180);
            for (double t : {0.25, 0.5, 0.75}) colours.push_back(over(a, t, b));
        }
    }
    Lumas lumas;
    for (const RGB &c : colours) {
        lumas.add(c);
        if (light) lumas.add(over(RGB{0, 0, 0}, kShadowAllowance, c));
    }
    return lumas.y;
}

// The wash rule from the header comment, written out again.
bool washHolds(const Scheme &s, double alpha, bool light) {
    const RGB ink = light ? RGB{0, 0, 0} : RGB{1, 1, 1};
    const RGB refs[2] = {light ? rgb8(255, 255, 255) : rgb8(30, 30, 30), light ? rgb8(240, 240, 240) : rgb8(42, 42, 42)};
    for (const RGB &ref : refs) {
        const RGB bg = over(s.wash, alpha, ref);
        if (contrastRatio(over(ink, 0.85, bg), bg) < 7.0) return false;
        const double secondaryAlpha = light ? 0.50 : 0.55;
        if (contrastRatio(over(ink, secondaryAlpha, bg), bg) < 0.85 * contrastRatio(over(ink, secondaryAlpha, ref), ref))
            return false;
    }
    return true;
}

void testContrastSweep() {
    TEST_CONTEXT("contrast sweep");
    double worstText[2] = {99, 99}, worstSecondary[2] = {99, 99}, lowestWash[2] = {1, 1};
    int palettes = 0, vivid = 0, textFails = 0, secondaryFails = 0, washFails = 0, capFails = 0;
    for (int h = 0; h < 360; h += 10) {
        for (double L : {0.1, 0.3, 0.5, 0.7, 0.9}) {
            for (double C : {0.0, 0.1, 0.3}) {
                const Palette p = checked(fromPixels(Pixels(32, 32, fromOKLCh(L, C, h))), "sweep");
                ++palettes;
                if (p.vivid) ++vivid;
                for (int k = 0; k < 2; ++k) {
                    const bool light = k == 1;
                    const Scheme &s = light ? p.light : p.dark;
                    const std::vector<double> behind = heroBackgroundLumas(s, light);
                    const double t = worstAgainst(s.text, behind), sec = worstAgainst(s.secondaryText, behind);
                    worstText[k] = std::min(worstText[k], t);
                    worstSecondary[k] = std::min(worstSecondary[k], sec);
                    if (t < 7.0) ++textFails;
                    if (sec < 4.5) ++secondaryFails;
                    if (!washHolds(s, s.washTopAlpha, light) || !washHolds(s, s.washFloorAlpha, light)) ++washFails;
                    const double cap = (light ? 0.30 : 0.45) * (p.vivid ? 1.0 : 0.5);
                    if (s.washTopAlpha > cap + 1e-12) ++capFails;
                    if (p.vivid) lowestWash[k] = std::min(lowestWash[k], s.washTopAlpha);
                }
            }
        }
    }
    CHECK_EQ(palettes, 540, "36 hues x 5 L x 3 C");
    CHECK_TRUE(vivid > 100 && vivid < 540, "the sweep holds vivid and neutral palettes");
    CHECK_EQ(textFails, 0, "text reaches 7:1 on every background, both schemes");
    CHECK_EQ(secondaryFails, 0, "secondary text reaches 4.5:1 on every background, both schemes");
    CHECK_EQ(washFails, 0, "the wash rule holds at the top and the floor, both schemes");
    CHECK_EQ(capFails, 0, "the wash never exceeds its cap (halved when neutral)");
    printf("  worst hero contrast: dark text %.2f, secondary %.2f; light (with the shadow) text %.2f, secondary %.2f\n",
           worstText[0], worstSecondary[0], worstText[1], worstSecondary[1]);
    printf("  lowest vivid wash top alpha: dark %.2f, light %.2f\n", lowestWash[0], lowestWash[1]);
}

// ---------------------------------------------------------------------------
// Drift table: SimPlaylist's port carries the same rows (see the header comment).

struct DriftRow {
    const char *name;
    bool vivid;
    double dominant[3], darkBase[3], lightBase[3], darkWash, lightWash;
};

const DriftRow kDrift[] = {
    // name, vivid, dominant, dark.base, light.base, dark.washTopAlpha, light.washTopAlpha (3 decimals)
    {"red", true, {0.902, 0.157, 0.157}, {0.147, 0.056, 0.046}, {1.000, 0.921, 0.910}, 0.430, 0.300},
    {"teal", true, {0.000, 0.502, 0.502}, {0.005, 0.104, 0.104}, {0.876, 0.962, 0.960}, 0.370, 0.300},
    {"navy", true, {0.078, 0.118, 0.431}, {0.058, 0.081, 0.157}, {0.919, 0.941, 1.000}, 0.400, 0.300},
    {"pale yellow", true, {0.980, 0.922, 0.588}, {0.103, 0.087, 0.008}, {0.957, 0.945, 0.866}, 0.380, 0.300},
    {"grey ramp", false, {0.465, 0.465, 0.465}, {0.086, 0.086, 0.086}, {0.941, 0.941, 0.941}, 0.190, 0.150},
    {"checker 60/40", true, {0.902, 0.471, 0.118}, {0.141, 0.064, 0.016}, {1.000, 0.925, 0.881}, 0.400, 0.300},
    {"white frame", true, {0.157, 0.353, 0.863}, {0.050, 0.084, 0.157}, {0.914, 0.943, 1.000}, 0.400, 0.300},
    {"gradient", true, {0.777, 0.247, 0.630}, {0.133, 0.056, 0.108}, {1.000, 0.913, 0.965}, 0.430, 0.300},
};

std::vector<uint8_t> driftInput(int index, int *width, int *height, bool *premultiplied) {
    *premultiplied = false;
    switch (index) {
        case 0: { *width = 32; *height = 32; return Pixels(32, 32, rgb8(230, 40, 40)).rgba; }
        case 1: { *width = 32; *height = 32; return Pixels(32, 32, rgb8(0, 128, 128)).rgba; }
        case 2: { *width = 32; *height = 32; return Pixels(32, 32, rgb8(20, 30, 110)).rgba; }
        case 3: { *width = 32; *height = 32; return Pixels(32, 32, rgb8(250, 235, 150)).rgba; }
        case 4: {
            Pixels ramp(32, 32, RGB{});
            for (int x = 0; x < 32; ++x) ramp.rect(x, 0, 1, 32, rgb8(x * 8, x * 8, x * 8));
            *width = 32; *height = 32;
            return ramp.rgba;
        }
        case 5: {
            *width = 40; *height = 40;
            return checkerboard(40, 4, rgb8(230, 120, 30), rgb8(40, 90, 220)).rgba;
        }
        case 6: {
            Pixels framed(64, 64, rgb8(255, 255, 255));
            framed.rect(12, 12, 40, 30, rgb8(40, 90, 220));
            *width = 64; *height = 64;
            return framed.rgba;
        }
        default: {
            Pixels gradient(48, 40, RGB{});
            for (int y = 0; y < 40; ++y) {
                for (int x = 0; x < 48; ++x) gradient.set(x, y, rgb8(x * 255 / 47, y * 255 / 39, 160), x < 24 && y < 20 ? 60 : 255);
            }
            *width = 48; *height = 40; *premultiplied = true;
            return gradient.premultiplied();
        }
    }
}

const char *const kDriftNames[] = {"red", "teal", "navy", "pale yellow", "grey ramp", "checker 60/40", "white frame", "gradient"};

bool rowMatches(const DriftRow &row, const Palette &p) {
    auto rgbMatches = [](const double expected[3], RGB c) {
        return near(c.r, expected[0], 0.0005 + 1e-9) && near(c.g, expected[1], 0.0005 + 1e-9) &&
               near(c.b, expected[2], 0.0005 + 1e-9);
    };
    return row.vivid == p.vivid && rgbMatches(row.dominant, p.dominant) && rgbMatches(row.darkBase, p.dark.base) &&
           rgbMatches(row.lightBase, p.light.base) && near(p.dark.washTopAlpha, row.darkWash, 0.0005 + 1e-9) &&
           near(p.light.washTopAlpha, row.lightWash, 0.0005 + 1e-9);
}

void printRow(const char *name, const Palette &p) {
    printf("    {\"%s\", %s, {%.3f, %.3f, %.3f}, {%.3f, %.3f, %.3f}, {%.3f, %.3f, %.3f}, %.3f, %.3f},\n", name,
           p.vivid ? "true" : "false", p.dominant.r, p.dominant.g, p.dominant.b, p.dark.base.r, p.dark.base.g,
           p.dark.base.b, p.light.base.r, p.light.base.g, p.light.base.b, p.dark.washTopAlpha, p.light.washTopAlpha);
}

void testDriftTable() {
    TEST_CONTEXT("drift table");
    const int count = int(sizeof kDriftNames / sizeof kDriftNames[0]);
    CHECK_EQ(int(sizeof kDrift / sizeof kDrift[0]), count, "one row per drift input");
    bool allMatch = true;
    for (int i = 0; i < count; ++i) {
        int width = 0, height = 0;
        bool premultiplied = false;
        const std::vector<uint8_t> pixels = driftInput(i, &width, &height, &premultiplied);
        const Palette p = checked(paletteFromPixels(pixels.data(), width, height, size_t(width) * 4, premultiplied),
                                  kDriftNames[i]);
        const bool matches = i < int(sizeof kDrift / sizeof kDrift[0]) && std::strcmp(kDrift[i].name, kDriftNames[i]) == 0 &&
                             rowMatches(kDrift[i], p);
        char what[96];
        snprintf(what, sizeof what, "%s matches its row", kDriftNames[i]);
        CHECK_TRUE(matches, what);
        allMatch = allMatch && matches;
    }
    if (!allMatch) {
        printf("  this build's rows:\n");
        for (int i = 0; i < count; ++i) {
            int width = 0, height = 0;
            bool premultiplied = false;
            const std::vector<uint8_t> pixels = driftInput(i, &width, &height, &premultiplied);
            printRow(kDriftNames[i], paletteFromPixels(pixels.data(), width, height, size_t(width) * 4, premultiplied));
        }
    }
}

// Printed, never asserted: a busy machine can't fail the build.
void reportCost() {
    Pixels picture(32, 32, RGB{});
    for (int y = 0; y < 32; ++y) {
        for (int x = 0; x < 32; ++x) picture.set(x, y, RGB{x / 31.0, y / 31.0, 0.5});
    }
    const int rounds = 200;
    auto start = std::chrono::steady_clock::now();
    bool valid = true;
    for (int i = 0; i < rounds; ++i) valid = valid && fromPixels(picture).valid;
    const double pixelsMs =
        std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / rounds;

    Pixels large(1024, 1024, rgb8(40, 90, 220));
    large.rect(0, 0, 512, 1024, rgb8(230, 120, 30));
    CGImageRef image = createImage(large, true);
    start = std::chrono::steady_clock::now();
    for (int i = 0; i < 20; ++i) valid = valid && paletteFromImage(image).valid;
    const double imageMs = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count() / 20;
    CGImageRelease(image);
    printf("  cost: %.3f ms from 32x32 pixels, %.3f ms from a 1024x1024 image (draw included)%s\n", pixelsMs, imageMs,
           valid ? "" : " (invalid?)");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testColourMath();
        testSolidColours();
        testNeutral();
        testSmallColourAreas();
        testTwoColours();
        testTransparency();
        testPremultipliedMatchesStraight();
        testInvalidAndTiny();
        testLargeImages();
        testDeterminism();
        testSchemes();
        testContrastSweep();
        testDriftTable();
        reportCost();
        printf("  %d palettes checked to lie in 0..1\n", g_rangeChecked);
    }
    TEST_MAIN_END();
}
