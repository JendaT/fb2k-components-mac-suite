#include "MacImages.h"
#include "Bridge.h"
#include "Services.h"
#include "common/tests/Check.h"
#import <ImageIO/ImageIO.h>
using namespace jl;

namespace {
struct Rgb { int r, g, b, a; };
Rgb at(const Image& i, int x, int y) {
    const std::uint8_t* p = i.rgba->data() + (y * i.width + x) * 4;
    return {p[0], p[1], p[2], p[3]};
}
bool close(Rgb a, Rgb b, int by) { return std::abs(a.r - b.r) <= by && std::abs(a.g - b.g) <= by && std::abs(a.b - b.b) <= by && std::abs(a.a - b.a) <= by; }

// Red, green, blue and white quarters, as seen upright: red top left, green top right.
Image quarters(int w, int h) {
    auto p = std::make_shared<Bytes>(static_cast<std::size_t>(w * h * 4));
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        const bool right = x >= w / 2, low = y >= h / 2;
        std::uint8_t* q = p->data() + (y * w + x) * 4;
        q[0] = !right || low ? (right || !low ? 255 : 0) : 0;
        q[1] = right ? 255 : 0;
        q[2] = low ? 255 : 0;
        q[3] = 255;
    }
    return {w, h, true, p};
}
NSData* file(CGImageRef image, CFStringRef type, NSDictionary* properties) {
    NSMutableData* out = [NSMutableData data];
    const CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, type, 1, nullptr);
    CGImageDestinationAddImage(d, image, (__bridge CFDictionaryRef)properties);
    CHECK(CGImageDestinationFinalize(d));
    CFRelease(d);
    return out;
}
Bytes jpegTurned(const Image& i, int orientation) {
    const CGImageRef c = newCGImage(i);
    const Bytes b = bytes(file(c, CFSTR("public.jpeg"), @{(__bridge NSString*)kCGImagePropertyOrientation: @(orientation), (__bridge NSString*)kCGImageDestinationLossyCompressionQuality: @1}));
    CGImageRelease(c);
    return b;
}
CGImageRef filled(CFStringRef space, CGFloat r, CGFloat g, CGFloat b) {
    const CGColorSpaceRef s = CGColorSpaceCreateWithName(space);
    const CGContextRef c = CGBitmapContextCreate(nullptr, 8, 8, 8, 0, s, static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast));
    const CGFloat parts[4] = {r, g, b, 1};
    const CGColorRef colour = CGColorCreate(s, parts);
    CGContextSetFillColorWithColor(c, colour);
    CGContextFillRect(c, CGRectMake(0, 0, 8, 8));
    const CGImageRef out = CGBitmapContextCreateImage(c);
    CGColorRelease(colour);
    CGContextRelease(c);
    CGColorSpaceRelease(s);
    return out;
}
// As Album Art's HeroImage.h and Biography decode, then drawn in sRGB.
Image today(const Bytes& b, int side) {
    NSData* d = [NSData dataWithBytes:b.data() length:b.size()];
    const CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)d, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCache: @NO});
    const CGImageRef i = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (__bridge NSString*)kCGImageSourceCreateThumbnailWithTransform: @YES, (__bridge NSString*)kCGImageSourceShouldCacheImmediately: @YES, (__bridge NSString*)kCGImageSourceThumbnailMaxPixelSize: @(side)});
    const std::size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i);
    auto p = std::make_shared<Bytes>(w * h * 4);
    const CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGContextRef c = CGBitmapContextCreate(p->data(), w, h, 8, w * 4, space, static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast));
    CGContextDrawImage(c, CGRectMake(0, 0, static_cast<CGFloat>(w), static_cast<CGFloat>(h)), i);
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    CGImageRelease(i);
    CFRelease(s);
    return {static_cast<int>(w), static_cast<int>(h), true, p};
}
}

TEST(pngGoesThereAndBack) {
    const auto codec = makeImageCodec();
    auto p = std::make_shared<Bytes>();
    for (int i = 0; i < 12; ++i) for (const int v : {i * 9, i * 5, i, 128}) p->push_back(static_cast<std::uint8_t>(v));
    for (const Image& in : {quarters(33, 20), Image{4, 3, true, p}}) {
        const auto file = codec->encodePng(in);
        CHECK(file);
        const auto out = codec->decode(file.value(), 0);
        CHECK(out && out.value().width == in.width && out.value().height == in.height && out.value().premultiplied);
        int far = 0;
        for (int y = 0; y < in.height; ++y) for (int x = 0; x < in.width; ++x) far += !close(at(out.value(), x, y), at(in, x, y), 1);
        CHECK_EQ(far, 0);
    }
    // The same colour, stored without multiplying.
    const Image straight{1, 1, false, std::make_shared<Bytes>(Bytes{200, 100, 50, 128})};
    const auto out = codec->decode(codec->encodePng(straight).value(), 0);
    CHECK(out && close(at(out.value(), 0, 0), {100, 50, 25, 128}, 1));
}

TEST(turnedPicturesComeUpright) {
    const auto codec = makeImageCodec();
    const Image stored = quarters(64, 32);
    for (int o = 1; o <= 8; ++o) @autoreleasepool {
        const Bytes f = jpegTurned(stored, o);
        const auto size = codec->readSize(f);
        CHECK(size && size.value() == (o >= 5 ? jl::Size{32, 64} : jl::Size{64, 32}));
        for (const int side : {0, 16}) {
            const auto i = codec->decode(f, side);
            CHECK(i);
            if (!i) continue;
            const int w = i.value().width, h = i.value().height;
            CHECK(side ? std::max(w, h) == 16 : (w == size.value().w && h == size.value().h));
            // Where the stored top left corner, which is red, has to come out.
            const bool right = o == 2 || o == 3 || o == 6 || o == 7, low = o == 3 || o == 4 || o == 7 || o == 8;
            CHECK(close(at(i.value(), right ? w - 2 : 1, low ? h - 2 : 1), {255, 0, 0, 255}, 12));
            const Image old = today(f, side ? side : 64);
            CHECK(old.width == w && old.height == h && *old.rgba == *i.value().rgba);
        }
    }
}

TEST(sizes) {
    const auto codec = makeImageCodec();
    const auto sized = [&](int w, int h, int side) {
        const auto i = codec->decode(codec->encodePng(quarters(w, h)).value(), side);
        CHECK(i);
        return i ? std::pair(i.value().width, i.value().height) : std::pair(0, 0);
    };
    CHECK((sized(40, 20, 100) == std::pair(40, 20)));              // never larger
    CHECK((sized(40, 20, -1) == std::pair(40, 20)));
    CHECK((sized(400, 200, 100) == std::pair(100, 50)));
    CHECK((sized(200, 400, 100) == std::pair(50, 100)));
    CHECK((sized(900, 600, 500) == std::pair(500, 333)));
    CHECK((sized(400, 1, 100) == std::pair(100, 1)));
}

TEST(coloursBecomeSrgb) {
    const auto codec = makeImageCodec();
    @autoreleasepool {
        const CGImageRef p3 = filled(kCGColorSpaceDisplayP3, 0.6, 0.4, 0.2);
        const auto i = codec->decode(bytes(file(p3, CFSTR("public.png"), @{})), 0);
        const Rgba e = toSrgb({{0.6, 0.4, 0.2, 1}, ColourSpace::DisplayP3});
        CHECK(i && close(at(i.value(), 4, 4), {static_cast<int>(std::lround(e.r * 255)), static_cast<int>(std::lround(e.g * 255)), static_cast<int>(std::lround(e.b * 255)), 255}, 1));
        CGImageRelease(p3);
        const CGImageRef green = filled(kCGColorSpaceDisplayP3, 0, 1, 0);   // outside sRGB
        const auto g = codec->decode(bytes(file(green, CFSTR("public.png"), @{})), 0);
        CHECK(g && close(at(g.value(), 4, 4), {0, 255, 0, 255}, 0));
        CGImageRelease(green);
        const CGImageRef cmyk = [] {
            const CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceGenericCMYK);
            const CGContextRef c = CGBitmapContextCreate(nullptr, 8, 8, 8, 0, s, static_cast<std::uint32_t>(kCGImageAlphaNone));
            CGContextSetCMYKFillColor(c, 0, 0, 0, 1, 1);
            CGContextFillRect(c, CGRectMake(0, 0, 8, 8));
            const CGImageRef out = CGBitmapContextCreateImage(c);
            CGContextRelease(c);
            CGColorSpaceRelease(s);
            return out;
        }();
        const auto k = codec->decode(bytes(file(cmyk, CFSTR("public.jpeg"), @{})), 0);
        CHECK(k && at(k.value(), 4, 4).r < 70 && at(k.value(), 4, 4).a == 255);
        CGImageRelease(cmyk);
    }
}

TEST(jpeg) {
    const auto codec = makeImageCodec();
    @autoreleasepool {
        const Image i = quarters(64, 64);
        const CGImageRef c = newCGImage(i);
        NSData* old = [[[NSBitmapImageRep alloc] initWithCGImage:c] representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.9}];
        CGImageRelease(c);
        CHECK(codec->encodeJpeg(i, 0.9).value() == bytes(old));
        CHECK(codec->encodeJpeg(i, 0.2).value().size() < codec->encodeJpeg(i, 1).value().size());
        CHECK(codec->encodeJpeg(i, 7).value() == codec->encodeJpeg(i, 1).value());
        const Image clear{8, 8, true, std::make_shared<Bytes>(256)};
        const auto white = codec->decode(codec->encodeJpeg(clear, 1).value(), 0);
        CHECK(white && close(at(white.value(), 4, 4), {255, 255, 255, 255}, 1));
    }
}

TEST(badFiles) {
    const auto codec = makeImageCodec();
    const auto refused = [&](const Bytes& b) {
        const auto s = codec->readSize(b);
        const auto i = codec->decode(b, 100);
        return !s && !i && s.error().kind == ErrorKind::Malformed && i.error().kind == ErrorKind::Malformed;
    };
    CHECK(refused({}));
    const std::string words = "no picture at all, only words";
    CHECK(refused(Bytes(words.begin(), words.end())));
    std::vector<std::uint8_t> noise;
    for (int i = 0; i < 200 * 200 * 4; ++i) noise.push_back(static_cast<std::uint8_t>(i % 4 == 3 ? 255 : (i * 7919) >> 5));
    const Image busy{200, 200, true, std::make_shared<Bytes>(noise)};
    const Bytes png = codec->encodePng(busy).value(), jpeg = codec->encodeJpeg(busy, 0.9).value();
    const auto cut = [&](const Bytes& whole, std::size_t length) { return codec->decode(ByteView(whole).first(length), 0); };
    for (const Bytes& whole : {png, jpeg}) CHECK(!cut(whole, 20));
    CHECK(!cut(png, png.size() / 2));                              // ImageIO gives a clear picture
    const auto part = cut(jpeg, jpeg.size() / 2);                  // and here the upper half
    CHECK(part && at(part.value(), 5, 5).a == 255);
    CHECK(!codec->decode(codec->encodePng({8, 8, true, std::make_shared<Bytes>(256)}).value(), 0));
    for (const Image& i : {Image{}, Image{2, 2, true, nullptr}, Image{2, 2, true, std::make_shared<Bytes>(15)}, Image{-1, -1, true, std::make_shared<Bytes>(4)}, Image{0, 5, true, std::make_shared<Bytes>()}}) {
        CHECK(!codec->encodePng(i) && !codec->encodeJpeg(i, 0.9));
        CHECK(newCGImage(i) == nullptr);
    }
}

TEST(drawnToAnExactSize) {
    @autoreleasepool {
        const CGImageRef c = newCGImage(quarters(64, 64));
        const Image i = drawn(c, 20, 10);
        CHECK(i.width == 20 && i.height == 10 && isOpaque(i) && !isClear(i));
        CHECK(close(at(i, 1, 1), {255, 0, 0, 255}, 2) && close(at(i, 18, 8), {255, 255, 255, 255}, 2));
        CHECK(*drawn(c).rgba == *quarters(64, 64).rgba);
        CHECK(!drawn(c, 0, 10).rgba && !drawn(nullptr, 5, 5).rgba);
        CGImageRelease(c);
        CHECK(isClear({2, 1, true, std::make_shared<Bytes>(8)}));
        CHECK(!isClear({}) && !isOpaque({}));
    }
}
