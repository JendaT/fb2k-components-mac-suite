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
// As Album Art's HeroImage.h and Biography decode.
CGImageRef decodedToday(const Bytes& b, int side) {
    NSData* d = [NSData dataWithBytes:b.data() length:b.size()];
    const CGImageSourceRef s = CGImageSourceCreateWithData((__bridge CFDataRef)d, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCache: @NO});
    const CGImageRef i = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (__bridge NSString*)kCGImageSourceCreateThumbnailWithTransform: @YES, (__bridge NSString*)kCGImageSourceShouldCacheImmediately: @YES, (__bridge NSString*)kCGImageSourceThumbnailMaxPixelSize: @(side)});
    CFRelease(s);
    return i;
}
// As it appears on a screen of that colour space. Releases it.
Image onScreen(CGImageRef i, CFStringRef screen = kCGColorSpaceSRGB) {
    const std::size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i);
    auto p = std::make_shared<Bytes>(w * h * 4);
    const CGColorSpaceRef space = CGColorSpaceCreateWithName(screen);
    const CGContextRef c = CGBitmapContextCreate(p->data(), w, h, 8, w * 4, space, static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast));
    CGContextDrawImage(c, CGRectMake(0, 0, static_cast<CGFloat>(w), static_cast<CGFloat>(h)), i);
    CGContextRelease(c);
    CGColorSpaceRelease(space);
    CGImageRelease(i);
    return {static_cast<int>(w), static_cast<int>(h), true, p};
}
Image today(const Bytes& b, int side) { return onScreen(decodedToday(b, side)); }
bool same(const Image& a, const Image& b) { return a.width == b.width && a.height == b.height && *a.rgba == *b.rgba; }

// 40 patches, many of them outside sRGB if the space is wider.
CGImageRef patches(CFStringRef space, int depth, bool clear) {
    const CGColorSpaceRef s = CGColorSpaceCreateWithName(space);
    const CGContextRef c = CGBitmapContextCreate(nullptr, 300, 200, static_cast<std::size_t>(depth), 0, s,
                                                 static_cast<std::uint32_t>(clear ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast) | static_cast<std::uint32_t>(depth == 16 ? kCGBitmapByteOrder16Little : kCGBitmapByteOrderDefault));
    for (int i = 0; i < 40; ++i) {
        const CGFloat parts[4] = {(i * 37 % 100) / 100.0, (i * 61 % 100) / 100.0, (i * 83 % 100) / 100.0, clear ? 0.2 * (i % 5 + 1) : 1};
        const CGColorRef colour = CGColorCreate(s, parts);
        CGContextSetFillColorWithColor(c, colour);
        CGContextFillRect(c, CGRectMake(i % 8 * 37.5, i / 8 * 40, 38, 40));
        CGColorRelease(colour);
    }
    const CGImageRef out = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    CGColorSpaceRelease(s);
    return out;
}
NSDictionary* resolution(int across, int down, int orientation) {
    NSMutableDictionary* p = [@{(__bridge NSString*)kCGImagePropertyDPIWidth: @(across), (__bridge NSString*)kCGImagePropertyDPIHeight: @(down)} mutableCopy];
    if (orientation) p[(__bridge NSString*)kCGImagePropertyOrientation] = @(orientation);
    return p;
}
// As SimPlaylist's RenderToBitmap makes a cover for its store.
NSBitmapImageRep* coverToday(NSData* file, int w, int h) {
    NSImage* source = [[NSImage alloc] initWithData:file];
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = NSMakeSize(w, h);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext* c = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    NSGraphicsContext.currentContext = c;
    c.imageInterpolation = NSImageInterpolationHigh;
    [source drawInRect:NSMakeRect(0, 0, w, h) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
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

// A picture that isn't in sRGB looks as it does today, on a screen that shows more colours too.
TEST(decodedKeepsItsColours) {
    struct Kind { CFStringRef space; int depth; CFStringRef type; };
    int wide = 0;
    for (const Kind& k : {Kind{kCGColorSpaceSRGB, 8, CFSTR("public.png")}, Kind{kCGColorSpaceDisplayP3, 16, CFSTR("public.png")}, Kind{kCGColorSpaceDisplayP3, 8, CFSTR("public.heic")}, Kind{kCGColorSpaceAdobeRGB1998, 8, CFSTR("public.jpeg")}})
        for (const int side : {0, 150}) @autoreleasepool {
            const CGImageRef c = patches(k.space, k.depth, false);
            const CGImageRef made = [&] { const Bytes f = bytes(file(c, k.type, @{})); return newDecoded(f, side); }();   // the file has gone when it is drawn
            const CGImageRef old = decodedToday(bytes(file(c, k.type, @{})), side ? side : 2048);
            CGImageRelease(c);
            CHECK(made && CGImageGetBitsPerComponent(made) == CGImageGetBitsPerComponent(old));
            if (!made) continue;
            CHECK(CFEqual(CGImageGetColorSpace(made), CGImageGetColorSpace(old)));
            const Image narrow = drawn(made), now = onScreen(made, kCGColorSpaceDisplayP3);
            CHECK(same(now, onScreen(old, kCGColorSpaceDisplayP3)));
            wide += !same(now, onScreen(newCGImage(narrow), kCGColorSpaceDisplayP3));
        }
    CHECK(wide >= 6);                                              // the test's colours do need it
    CHECK(newDecoded({}, 0) == nullptr);
}

TEST(pixelsThatArentSquare) {
    const auto codec = makeImageCodec();
    const CGImageRef c = patches(kCGColorSpaceSRGB, 8, false);
    for (const CFStringRef type : {CFSTR("public.jpeg"), CFSTR("public.png"), CFSTR("public.tiff")})
        for (const int orientation : {0, 1, 6}) @autoreleasepool {
            const Bytes f = bytes(file(c, type, resolution(72, 144, orientation)));
            const jl::Size stored = orientation == 6 ? jl::Size{200, 300} : jl::Size{300, 200};
            const auto size = codec->readSize(f);
            CHECK(size && size.value() == stored);
            for (const int side : {0, 150}) {
                const auto i = codec->decode(f, side);
                CHECK(i && same(i.value(), today(f, side ? side : 2048)));
                if (i && side == 0) CHECK(i.value().width == (orientation == 6 ? 100 : 300) && i.value().height == (orientation == 6 ? 300 : 100));
            }
            const CGImageRef pixels = newPixels(f);
            CHECK(pixels && static_cast<double>(CGImageGetWidth(pixels)) == stored.w && static_cast<double>(CGImageGetHeight(pixels)) == stored.h);
            CGImageRelease(pixels);
        }
    CGImageRelease(c);
}

TEST(coversForTheStoreAreAsToday) {
    const CGColorSpaceRef generic = NSColorSpace.genericRGBColorSpace.CGColorSpace;
    int other = 0;
    for (const CFStringRef space : {kCGColorSpaceSRGB, kCGColorSpaceDisplayP3}) for (const bool clear : {false, true}) {
        const CGImageRef c = patches(space, 8, clear);
        for (const CFStringRef type : {CFSTR("public.jpeg"), CFSTR("public.png"), CFSTR("public.heic")}) for (const int orientation : {1, 6}) @autoreleasepool {
            NSData* f = file(c, type, resolution(72, 144, orientation));
            const CGImageRef pixels = newPixels(bytes(f));
            for (const auto& [w, h] : {std::pair(300, 200), std::pair(100, 70)}) {
                NSBitmapImageRep* old = coverToday(f, w, h);
                const CGImageRef made = newDrawn(pixels, w, h, generic);
                CHECK(made);
                NSBitmapImageRep* now = [[NSBitmapImageRep alloc] initWithCGImage:made];
                bool equal = now.pixelsWide == w && now.pixelsHigh == h && [now.colorSpace isEqual:old.colorSpace];
                for (int y = 0; equal && y < h; ++y) equal = std::memcmp(old.bitmapData + y * old.bytesPerRow, now.bitmapData + y * now.bytesPerRow, static_cast<std::size_t>(w) * 4) == 0;
                CHECK(equal);
                CHECK([[now representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.9}] isEqual:[old representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.9}]]);
                CHECK(isOpaque(drawn(made)) == !(clear && !CFEqual(type, CFSTR("public.jpeg"))));
                other += !same(drawn(pixels, w, h), onScreen(CGImageRetain(old.CGImage)));
                CGImageRelease(made);
            }
            CGImageRelease(pixels);
        }
        CGImageRelease(c);
    }
    CHECK(other > 0);                                              // drawn alone gives other colours
    CHECK(newDrawn(nullptr, 5, 5, generic) == nullptr && newPixels({}) == nullptr);
    const CGImageRef nothing = newCGImage({8, 8, true, std::make_shared<Bytes>(256)});
    CHECK(newDrawn(nothing, 4, 4, generic) == nullptr);
    CGImageRelease(nothing);
}

TEST(theLargestOfSeveral) {
    @autoreleasepool {
        NSMutableData* out = [NSMutableData data];
        const CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out, CFSTR("public.tiff"), 3, nullptr);
        for (const int side : {16, 64, 32}) {
            const CGImageRef c = newCGImage(quarters(side, side));
            CGImageDestinationAddImage(d, c, nullptr);
            CGImageRelease(c);
        }
        CHECK(CGImageDestinationFinalize(d));
        CFRelease(d);
        const CGImageRef largest = newPixels(bytes(out));
        CHECK_EQ(CGImageGetWidth(largest), 64u);
        CGImageRelease(largest);
    }
}

TEST(notTheCamerasPreview) {
    @autoreleasepool {
        const CGImageRef c = newCGImage(quarters(1200, 800));
        NSData* plain = file(c, CFSTR("public.jpeg"), @{});
        const Bytes f = bytes(file(c, CFSTR("public.jpeg"), @{(__bridge NSString*)kCGImageDestinationEmbedThumbnail: @YES}));
        CGImageRelease(c);
        CHECK(f.size() > plain.length);
        const auto i = makeImageCodec()->decode(f, 600);
        CHECK(i && i.value().width == 600 && i.value().height == 400);
    }
}

TEST(aSmallFileCantClaimGigabytes) {
    @autoreleasepool {
        constexpr std::size_t side = 17000, row = (side + 7) / 8;      // one bit a pixel
        const CGColorSpaceRef grey = CGColorSpaceCreateDeviceGray();
        const CGDataProviderRef zeros = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSMutableData dataWithLength:row * side]);
        const CGImageRef c = CGImageCreate(side, side, 1, 1, row, grey, static_cast<std::uint32_t>(kCGImageAlphaNone), zeros, nullptr, false, kCGRenderingIntentDefault);
        const Bytes png = bytes(file(c, CFSTR("public.png"), @{}));
        CGImageRelease(c);
        CGDataProviderRelease(zeros);
        CGColorSpaceRelease(grey);
        CHECK(png.size() < 1000000);
        const auto codec = makeImageCodec();
        const auto size = codec->readSize(png);
        CHECK(size && size.value() == jl::Size{side, side});
        const auto i = codec->decode(png, 0);
        CHECK(!i && i.error().kind == ErrorKind::TooLarge);
        CHECK(newDecoded(png, 0) == nullptr);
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

namespace {
// As Album Art and SimPlaylist each had it.
palette::Palette paletteToday(CGImageRef image) {
    std::vector<std::uint8_t> pixels(32 * 32 * 4, 0);
    const CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGContextRef c = CGBitmapContextCreate(pixels.data(), 32, 32, 8, 32 * 4, srgb, static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextSetBlendMode(c, kCGBlendModeCopy);
    CGContextDrawImage(c, CGRectMake(0, 0, 32, 32), image);
    CGContextRelease(c);
    return palette::paletteFromPixels(pixels.data(), 32, 32, 32 * 4, true);
}
bool same(Rgba a, Rgba b) { return a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a; }
bool same(const palette::Scheme& a, const palette::Scheme& b) {
    return same(a.base, b.base) && same(a.text, b.text) && same(a.secondaryText, b.secondaryText) && same(a.wash, b.wash) && a.bandLMin == b.bandLMin && a.bandLMax == b.bandLMax
        && a.bandChromaMax == b.bandChromaMax && a.washTopAlpha == b.washTopAlpha && a.washFloorAlpha == b.washFloorAlpha;
}
}

TEST(palettesOfCovers) {
    std::uint32_t x = 7;
    const auto next = [&] { x = x * 1664525 + 1013904223; return x >> 24; };
    int valid = 0;
    for (int i = 0; i < 60; ++i) {
        const int w = 1 + static_cast<int>(next()), h = 1 + static_cast<int>(next());
        const std::uint32_t red = next(), least = i % 3 == 0 ? 255 : next();   // every third is opaque
        auto p = std::make_shared<Bytes>(static_cast<std::size_t>(w) * static_cast<std::size_t>(h) * 4);
        for (std::size_t at = 0; at < p->size(); at += 4) {
            const std::uint32_t alpha = std::max(least, next());
            for (std::size_t k = 0; k < 3; ++k) (*p)[at + k] = static_cast<std::uint8_t>((k == 0 ? red : next() / 2) * alpha / 255);
            (*p)[at + 3] = static_cast<std::uint8_t>(alpha);
        }
        const CGImageRef image = newCGImage({w, h, true, p});
        const palette::Palette ours = paletteFromImage(image), today = paletteToday(image);
        CGImageRelease(image);
        valid += ours.valid;
        CHECK(ours.valid == today.valid && ours.vivid == today.vivid && same(ours.dominant, today.dominant) && same(ours.dark, today.dark) && same(ours.light, today.light));
    }
    CHECK(valid > 30);
    for (const CFStringRef space : {kCGColorSpaceDisplayP3, kCGColorSpaceAdobeRGB1998, kCGColorSpaceSRGB}) {
        const CGImageRef image = filled(space, 0.9, 0.2, 0.1);
        CHECK(paletteFromImage(image).valid && same(paletteFromImage(image).dominant, paletteToday(image).dominant));
        CGImageRelease(image);
    }
    CHECK(!paletteFromImage(nullptr).valid);
}
