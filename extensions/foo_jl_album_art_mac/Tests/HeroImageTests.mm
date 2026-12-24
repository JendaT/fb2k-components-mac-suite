//
//  HeroImageTests.mm
//  foo_jl_album_art_mac
//
//  The Hero view's decode (Core/HeroImage.h) on PNG and JPEG bytes written
//  here with CGImageDestination from synthetic images: the size cap on the
//  longer side, a small image kept at its own size, EXIF orientation 6
//  swapping width and height, and empty or corrupt bytes giving NULL.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/HeroImage.h"
#include "album_art/HeroImageSizes.h"

#include <cstdlib>
#include <vector>

using namespace albumart_hero;
using namespace jl::album_art;

namespace {

// A w x h image: red at the top-left, blue at the bottom-right, a gradient between.
CGImageRef makeImage(size_t w, size_t h) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, w * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    CGContextSetRGBFillColor(ctx, 0.2, 0.6, 0.3, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
    CGContextSetRGBFillColor(ctx, 1, 0, 0, 1);
    CGContextFillRect(ctx, CGRectMake(0, h * 0.75, w * 0.25, h * 0.25));
    CGContextSetRGBFillColor(ctx, 0, 0, 1, 1);
    CGContextFillRect(ctx, CGRectMake(w * 0.75, 0, w * 0.25, h * 0.25));
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

CFDataRef encode(CGImageRef image, CFStringRef type, int orientation) {
    CFMutableDataRef data = CFDataCreateMutable(kCFAllocatorDefault, 0);
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(data, type, 1, nullptr);
    CFDictionaryRef props = nullptr;
    if (orientation > 0) {
        CFNumberRef o = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &orientation);
        const void* keys[] = {kCGImagePropertyOrientation};
        const void* values[] = {o};
        props = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1, &kCFTypeDictionaryKeyCallBacks,
                                   &kCFTypeDictionaryValueCallBacks);
        CFRelease(o);
    }
    CGImageDestinationAddImage(dest, image, props);
    CGImageDestinationFinalize(dest);
    if (props) CFRelease(props);
    CFRelease(dest);
    return data;
}

void testPNG() {
    TEST_CONTEXT("png");
    CGImageRef src = makeImage(300, 200);
    CFDataRef png = encode(src, CFSTR("public.png"), 0);
    CGImageRef full = createHeroImage(png, kHeroDisplayPixels);
    CHECK_TRUE(full != nullptr, "decodes");
    if (full) {
        CHECK_EQ(CGImageGetWidth(full), 300, "keeps its width under the cap");
        CHECK_EQ(CGImageGetHeight(full), 200, "keeps its height under the cap");
        CGImageRelease(full);
    }
    CGImageRef thumb = createHeroImage(png, kHeroThumbPixels);
    CHECK_TRUE(thumb != nullptr, "decodes small");
    if (thumb) {
        CHECK_EQ(CGImageGetWidth(thumb), 256, "the longer side at the cap");
        CHECK_TRUE(std::labs((long)CGImageGetHeight(thumb) - 171) <= 1, "the aspect kept");
        CGImageRelease(thumb);
    }
    CFRelease(png);
    CGImageRelease(src);
}

void testCap() {
    TEST_CONTEXT("cap");
    CGImageRef src = makeImage(3000, 1000);
    CFDataRef jpeg = encode(src, CFSTR("public.jpeg"), 0);
    CGImageRef img = createHeroImage(jpeg, kHeroDisplayPixels);
    CHECK_TRUE(img != nullptr, "decodes a large JPEG");
    if (img) {
        CHECK_EQ(CGImageGetWidth(img), 2048, "capped at 2048");
        CHECK_TRUE(std::labs((long)CGImageGetHeight(img) - 683) <= 1, "aspect kept at the cap");
        CGImageRelease(img);
    }
    CGImageRef tall = makeImage(500, 2600);
    CFDataRef tallPNG = encode(tall, CFSTR("public.png"), 0);
    CGImageRef tallImg = createHeroImage(tallPNG, kHeroDisplayPixels);
    CHECK_TRUE(tallImg && CGImageGetHeight(tallImg) == 2048, "a tall image capped on its height");
    if (tallImg) CGImageRelease(tallImg);
    CFRelease(tallPNG);
    CGImageRelease(tall);
    CFRelease(jpeg);
    CGImageRelease(src);
}

void testOrientation() {
    TEST_CONTEXT("orientation");
    CGImageRef src = makeImage(300, 200);
    CFDataRef jpeg = encode(src, CFSTR("public.jpeg"), 6);
    CGImageRef img = createHeroImage(jpeg, kHeroDisplayPixels);
    CHECK_TRUE(img != nullptr, "decodes");
    if (img) {
        CHECK_EQ(CGImageGetWidth(img), 200, "orientation 6 swaps: width");
        CHECK_EQ(CGImageGetHeight(img), 300, "orientation 6 swaps: height");
        CGImageRelease(img);
    }
    CFRelease(jpeg);
    CGImageRelease(src);
}

void testBad() {
    TEST_CONTEXT("bad bytes");
    CHECK_TRUE(createHeroImage(nullptr, 256) == nullptr, "null bytes");
    CFDataRef empty = CFDataCreate(kCFAllocatorDefault, nullptr, 0);
    CHECK_TRUE(createHeroImage(empty, 256) == nullptr, "empty bytes");
    CFRelease(empty);
    std::vector<uint8_t> junk(4096);
    for (size_t i = 0; i < junk.size(); ++i) junk[i] = static_cast<uint8_t>((i * 7919u) ^ 0x5a);
    CFDataRef garbage = CFDataCreate(kCFAllocatorDefault, junk.data(), (CFIndex)junk.size());
    CHECK_TRUE(createHeroImage(garbage, 256) == nullptr, "garbage");
    CFRelease(garbage);
    // A PNG cut short after its header.
    CGImageRef src = makeImage(64, 64);
    CFDataRef png = encode(src, CFSTR("public.png"), 0);
    CFDataRef cut = CFDataCreate(kCFAllocatorDefault, CFDataGetBytePtr(png), 40);
    CGImageRef partial = createHeroImage(cut, 256);
    CHECK_TRUE(partial == nullptr, "a truncated PNG");
    if (partial) CGImageRelease(partial);
    CHECK_TRUE(createHeroImage(png, 0) == nullptr, "a zero cap");
    CFRelease(cut);
    CFRelease(png);
    CGImageRelease(src);
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testPNG();
        testCap();
        testOrientation();
        testBad();
    }
    return test_summary("HeroImageTests");
}
