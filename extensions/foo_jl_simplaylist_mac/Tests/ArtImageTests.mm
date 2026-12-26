//
//  ArtImageTests.mm
//  foo_simplaylist_mac
//
//  A cover's pixels through the store's formats: that a hit shows what a miss shows, and that going
//  through JPEG doesn't shift the colours. Album colors (P13 S1, Core/ArtWashImage.h): a decode attaches no
//  wash while they aren't wanted, and while they are, a coloured cover's wash at its hue, a grey cover's
//  neutral one, none for a cover with too few opaque pixels, the same pixels either way, a flat cover's glow
//  in its wash's colour, and a hit's wash the miss's. The flag's follow of the stored option: the clear once
//  per turn on.
//
// TEST_FRAMEWORKS: CoreGraphics
// TEST_FRAMEWORKS: AppKit

#import <Cocoa/Cocoa.h>
#import "../src/Core/ArtImage.h"
#import "../src/Core/ArtStorePlatform.h"
#include "../src/Core/ShutdownGate.h"
#import "../src/Core/ArtWashImage.h"
#include "simplaylist/ArtSize.h"
#include "../src/Core/CoreNames.h"
#import "Bridge.h"
#import "TestHarness.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>

using namespace simplaylist::art;

// A source whose first real draw raises, which is where a lazy decode is forced.
@interface RaisingRep : NSImageRep
@end

@implementation RaisingRep
- (BOOL)draw {
    [NSException raise:NSImageCacheException format:@"drawn in a test"];
    return NO;
}
@end

namespace {

NSBitmapImageRep *bitmapOf(NSImage *image) {
    for (NSImageRep *rep in image.representations) {
        if ([rep isKindOfClass:[NSBitmapImageRep class]]) return (NSBitmapImageRep *)rep;
    }
    return nil;
}

// A soft picture with no alpha, as a scan is, as a file's bytes.
NSData *opaqueFile(int width, int height, NSBitmapImageFileType type = NSBitmapImageFileTypeJPEG) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
                                                                 bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            unsigned char *p = rep.bitmapData + y * rep.bytesPerRow + x * 3;
            p[0] = (unsigned char)(x * 255 / width);
            p[1] = (unsigned char)(y * 255 / height);
            p[2] = (unsigned char)(128 + 100 * sin(x * 0.02) * cos(y * 0.02));
        }
    }
    return [rep representationUsingType:type properties:@{NSImageCompressionFactor: @0.95}];
}

// The same, with a corner see-through.
NSData *alphaFile(int width, int height) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            unsigned char *p = rep.bitmapData + y * rep.bytesPerRow + x * 4;
            const bool clear = x < width / 4 && y < height / 4;
            p[0] = clear ? 0 : 200;
            p[1] = clear ? 0 : 100;
            p[2] = clear ? 0 : 50;
            p[3] = clear ? 0 : 255;
        }
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

// A JPEG up to the end of its scan's header, with no scan.
NSData *cutAfterHeaders(NSData *jpeg) {
    const unsigned char *bytes = (const unsigned char *)jpeg.bytes;
    for (NSUInteger i = 0; i + 3 < jpeg.length; i++) {
        if (bytes[i] == 0xFF && bytes[i + 1] == 0xDA) {
            const NSUInteger length = ((NSUInteger)bytes[i + 2] << 8) | bytes[i + 3];
            return [jpeg subdataWithRange:NSMakeRange(0, i + 2 + length)];
        }
    }
    return nil;
}

// A PNG cut inside its first data chunk.
NSData *cutInFirstData(NSData *png) {
    const NSRange found = [png rangeOfData:[@"IDAT" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, png.length)];
    return found.location == NSNotFound ? nil : [png subdataWithRange:NSMakeRange(0, found.location + found.length + 16)];
}

bool samePixels(NSImage *a, NSImage *b) {
    NSBitmapImageRep *left = bitmapOf(a);
    NSBitmapImageRep *right = bitmapOf(b);
    if (!left || !right || left.pixelsWide != right.pixelsWide || left.pixelsHigh != right.pixelsHigh) return false;
    for (NSInteger y = 0; y < left.pixelsHigh; y++) {
        if (memcmp(left.bitmapData + y * left.bytesPerRow, right.bitmapData + y * right.bytesPerRow, (size_t)left.pixelsWide * 4) != 0) return false;
    }
    return true;
}

NSSize pixels(NSImage *image) {
    NSBitmapImageRep *rep = bitmapOf(image);
    return rep ? NSMakeSize(rep.pixelsWide, rep.pixelsHigh) : NSZeroSize;
}

void testSizes() {
    g_context = "sizes";
    NSImage *wide = artFromBytes(opaqueFile(1500, 750));
    CHECK(NSEqualSizes(pixels(artForStore(wide)), NSMakeSize(512, 256)), "the store's copy keeps its shape");
    CHECK(NSEqualSizes(pixels(artResize(wide, 128)), NSMakeSize(128, 128)), "a panel's is capped per side");

    NSImage *small = artFromBytes(opaqueFile(300, 100));
    CHECK(NSEqualSizes(pixels(artForStore(small)), NSMakeSize(300, 100)), "nothing is blown up for the store");
    CHECK(NSEqualSizes(pixels(artResize(small, 128)), NSMakeSize(128, 100)), "a short side stays short");

    NSImage *square = artFromBytes(opaqueFile(2000, 2000));
    CHECK(NSEqualSizes(pixels(artForStore(square)), NSMakeSize(512, 512)), "a square one fills the store's size");
    NSImage *thin = artFromBytes(opaqueFile(4000, 2));
    CHECK(NSEqualSizes(pixels(artForStore(thin)), NSMakeSize(512, 1)), "a side never goes to nothing");

    // A panel's image from the store's copy, as a hit and a miss both make it.
    NSImage *stored = artForStore(wide);
    ArtKind kind = ArtKind::NoArt;
    NSData *encoded = artEncode(stored, &kind);
    CHECK(NSEqualSizes(pixels(artDecode(encoded, 128)), NSMakeSize(128, 128)), "stored in shape, decoded per side");
    CHECK(NSEqualSizes(pixels(artDecode(encoded, 512)), NSMakeSize(512, 256)), "at the store's size, what it has");
}

void testFormats() {
    g_context = "formats";
    ArtKind kind = ArtKind::NoArt;
    NSData *encoded = artEncode(artForStore(artFromBytes(opaqueFile(1000, 1000))), &kind);
    CHECK(encoded.length > 0, "an opaque cover encodes");
    CHECK(kind == ArtKind::Jpeg, "as JPEG");
    const unsigned char *bytes = (const unsigned char *)encoded.bytes;
    CHECK(encoded.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8, "the bytes say so");

    encoded = artEncode(artForStore(artFromBytes(opaqueFile(600, 600, NSBitmapImageFileTypePNG))), &kind);
    CHECK(kind == ArtKind::Jpeg, "an opaque PNG source is opaque all the same");

    encoded = artEncode(artForStore(artFromBytes(alphaFile(1000, 1000))), &kind);
    CHECK(encoded.length > 0, "a cover with alpha encodes");
    CHECK(kind == ArtKind::Png, "as PNG");
    bytes = (const unsigned char *)encoded.bytes;
    CHECK(encoded.length > 3 && bytes[0] == 0x89 && bytes[1] == 'P', "the bytes say so");

    NSBitmapImageRep *decoded = bitmapOf(artDecode(encoded, 512));
    CHECK(decoded != nil, "it decodes");
    if (decoded) {
        CHECK_EQ(decoded.bitmapData[3], 0, "and the see-through corner still is");
        CHECK_EQ(decoded.bitmapData[(size_t)(decoded.pixelsHigh - 1) * decoded.bytesPerRow + (size_t)(decoded.pixelsWide - 1) * 4 + 3], 255, "and the far one isn't");
    }
}

// A miss: the host's bytes rendered for the store and encoded, and what a panel's shown is the decode of that,
// which is what the art cache does. A hit: those bytes through a store's file, then the same decode.
void testHitEqualsMiss() {
    g_context = "a hit shows what a miss shows";
    char pattern[] = "/tmp/spl_artimage_XXXXXX";
    const std::string root = mkdtemp(pattern);
    simplaylist::ShutdownGate gate;
    ArtStore::Limits limits;
    limits.minFreeBytes = 0;
    QuitGateOf<simplaylist::ShutdownGate> quit(gate);
    ArtStore store(root + "/art", limits, quit, artStorePlatform(nullptr));

    const struct {
        NSData *file;
        ArtKind kind;
        const char *what;
    } kSources[] = {
        {opaqueFile(1400, 1400), ArtKind::Jpeg, "a JPEG row"},
        {opaqueFile(1400, 700), ArtKind::Jpeg, "not square"},
        {opaqueFile(300, 300), ArtKind::Jpeg, "smaller than the store's size"},
        {alphaFile(1400, 1400), ArtKind::Png, "a PNG row"},
    };
    for (const auto &source : kSources) {
        const std::string cover = artStoreKey(source.what, 0);
        NSImage *image = artFromBytes(source.file);
        ArtEntry entry;
        entry.sourceHash = artSourceHash(source.file.bytes, source.file.length);
        NSData *payload = artEncode(artForStore(image), &entry.kind);
        CHECK(payload != nil, source.what);
        entry.payload = std::make_shared<const jl::Bytes>(jl::bytes(payload));
        CHECK(entry.kind == source.kind, source.what);
        CHECK(store.write(cover, entry), source.what);
        const std::optional<ArtEntry> stored = store.read(cover);
        CHECK(stored && stored->kind == entry.kind && stored->sourceHash == entry.sourceHash, source.what);
        if (!stored) continue;
        const NSSize kept = pixels(artForStore(image));

        for (const CGFloat size : {32.0, 64.0, 127.0, 128.0, 256.0, 296.0, 308.0, 511.0, 512.0}) {
            NSImage *miss = artDecode(payload, size);
            NSImage *hit = artDecode(jl::data(stored->payload), size);
            CHECK(miss && hit && miss != hit, source.what);
            CHECK(samePixels(miss, hit), source.what);
            CHECK(NSEqualSizes(pixels(hit), NSMakeSize(MIN(size, kept.width), MIN(size, kept.height))), "at that size, capped per side");
        }
        ArtKind again = ArtKind::NoArt;
        CHECK([artEncode(artForStore(artFromBytes(source.file)), &again) isEqualToData:payload], "and the same source makes the same bytes");
    }

    // Going through the encode does something, so those two matching says something: the source straight to a size,
    // as a miss drew it before the store, comes out otherwise.
    NSImage *source = artFromBytes(kSources[0].file);
    ArtKind kind = ArtKind::NoArt;
    CHECK(!samePixels(artResize(source, 308), artDecode(artEncode(artForStore(source), &kind), 308)), "not the source at that size");
    [[NSFileManager defaultManager] removeItemAtPath:@(root.c_str()) error:nil];
}

// What a panel's draw does with a decoded cover. Sized by ArtSize.h and on whole device pixels, what lands
// is the decode's own pixels, so there's one resample and not two. Off them, all of it is resampled.
void testDrawnOneToOne() {
    ArtKind kind = ArtKind::NoArt;
    NSData *encoded = artEncode(artForStore(artFromBytes(opaqueFile(1400, 1400))), &kind);
    const struct {
        CGFloat scale;
        CGFloat points;
        CGFloat x;
        CGFloat y;
        bool oneToOne;
        const char *what;
    } kCases[] = {
        {2, 154, 6, 20, true, "at 2x"},
        {2, 148, 6, 20, true, "at inline's rows"},
        {2, 64, 6, 20, true, "at the default"},
        {2, 154, 6.5, 20.5, true, "half a point is a whole pixel at 2x"},
        {1, 154, 6, 20, true, "at 1x"},
        {1, 65, 7, 20, true, "an odd size at 1x"},
        {2, 154, 6.25, 20, false, "a quarter point at 2x is half a pixel"},
        {1, 154, 6.5, 20, false, "half a point at 1x is half a pixel"},
        {1, 154, 6, 20.5, false, "and across as down"},
    };
    for (const auto &c : kCases) {
        g_context = c.what;
        NSImage *cover = artDecode(encoded, artDecodePixels(c.points, c.scale));
        NSBitmapImageRep *decoded = bitmapOf(cover);
        CHECK(decoded != nil, "it decodes");
        if (!decoded) continue;
        const CGFloat page = 400;
        NSBitmapImageRep *out = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(page * c.scale) pixelsHigh:(NSInteger)(page * c.scale)
                                                                     bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                    colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:32];
        out.size = NSMakeSize(page, page);
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:out]];
        [cover drawInRect:NSMakeRect(c.x, c.y, artDrawnPixels(c.points, c.scale) / c.scale, artDrawnPixels(c.points, c.scale) / c.scale)
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
        [NSGraphicsContext restoreGraphicsState];

        const NSInteger left = lround(c.x * c.scale);
        const NSInteger top = (NSInteger)(page * c.scale) - lround(c.y * c.scale) - decoded.pixelsHigh;
        long differing = 0;
        for (NSInteger y = 0; y < decoded.pixelsHigh; y++) {
            for (NSInteger x = 0; x < decoded.pixelsWide; x++) {
                const unsigned char *want = decoded.bitmapData + y * decoded.bytesPerRow + x * 4;
                const unsigned char *got = out.bitmapData + (y + top) * out.bytesPerRow + (x + left) * 4;
                if (memcmp(want, got, 3) != 0) differing++;
            }
        }
        CHECK((differing == 0) == c.oneToOne, c.oneToOne ? "every pixel is the decode's" : "and this one isn't");
    }
}

void testColourBias() {
    g_context = "JPEG doesn't shift the colours";
    NSImage *source = artFromBytes(opaqueFile(1400, 1400));
    NSImage *before = artResize(source, 256);
    ArtKind kind = ArtKind::NoArt;
    NSImage *after = artDecode(artEncode(artForStore(source), &kind), 256);
    NSBitmapImageRep *left = bitmapOf(before);
    NSBitmapImageRep *right = bitmapOf(after);
    CHECK(left && right && left.pixelsWide == right.pixelsWide && left.pixelsHigh == right.pixelsHigh, "the same size");
    if (!left || !right) return;
    double sum[3] = {0, 0, 0};
    long worst = 0;
    const long count = left.pixelsWide * left.pixelsHigh;
    for (NSInteger y = 0; y < left.pixelsHigh; y++) {
        const unsigned char *a = left.bitmapData + y * left.bytesPerRow;
        const unsigned char *b = right.bitmapData + y * right.bytesPerRow;
        for (NSInteger x = 0; x < left.pixelsWide; x++) {
            for (int c = 0; c < 3; c++) {
                const int difference = (int)b[x * 4 + c] - (int)a[x * 4 + c];
                sum[c] += difference;
                worst = MAX(worst, labs((long)difference));
            }
        }
    }
    for (int c = 0; c < 3; c++) {
        CHECK(fabs(sum[c] / count) <= 1.0, "bias at most 1 level");
    }
    CHECK(worst <= 12, "and nothing far off on a soft picture");
}

void testGarbage() {
    g_context = "what can't be rendered";
    const char garbage[] = "this is not an image file at all";
    NSData *bytes = [NSData dataWithBytes:garbage length:sizeof(garbage)];
    CHECK(artFromBytes(bytes) == nil, "garbage gives nil");
    CHECK(artDecode(bytes, 128) == nil, "at any size");
    CHECK(artFromBytes(nil) == nil, "nothing gives nil");
    CHECK(artFromBytes([NSData data]) == nil, "empty gives nil");
    CHECK(artDecode(nil, 128) == nil, "and decodes to nil");
    ArtKind kind = ArtKind::Jpeg;
    CHECK(artEncode([[NSImage alloc] init], &kind) == nil, "an image with no bitmap doesn't encode");
    CHECK(artResize([[NSImage alloc] init], 128) == nil, "or resize");
    CHECK(artForStore([[NSImage alloc] init]) == nil, "for the store either");

    NSData *real = opaqueFile(64, 64);
    CHECK(artDecode([real subdataWithRange:NSMakeRange(0, 40)], 128) == nil, "a file cut off in its headers gives nil");
}

// What passes artFromBytes, which is lazy, and then won't render. A candidate that does this has to give way to
// the next one, so "it's an image" is decided by these calls, and nothing else. Which of them artFromBytes passes
// is up to the OS: what they come to isn't.
void testWontRender() {
    g_context = "an image that won't render";
    NSData *jpeg = opaqueFile(600, 600);
    NSData *png = opaqueFile(600, 600, NSBitmapImageFileTypePNG);
    const struct {
        NSData *bytes;
        const char *what;
    } kRows[] = {
        {[jpeg subdataWithRange:NSMakeRange(0, 40)], "a JPEG cut off in its headers"},
        {cutAfterHeaders(jpeg), "a JPEG cut just after them, which reports its size and draws nothing"},
        {[png subdataWithRange:NSMakeRange(0, 40)], "a PNG cut off in its headers"},
        {cutInFirstData(png), "a PNG cut in its first data chunk, the same"},
    };
    for (const auto &row : kRows) {
        NSImage *image = artFromBytes(row.bytes);
        CHECK(!image || artForStore(image) == nil, row.what);
        CHECK(!image || artResize(image, 128) == nil, "at a panel's size too");
        CHECK(artDecode(row.bytes, 128) == nil, "and as a decode");
    }

    // Cut later there's a picture to show, of which some is missing.
    CHECK(artForStore(artFromBytes([jpeg subdataWithRange:NSMakeRange(0, jpeg.length / 2)])) != nil, "a JPEG with some of its scan left still renders");

    CHECK(artForStore(artFromBytes(alphaFile(64, 64))) != nil, "partly clear is a cover");
    NSBitmapImageRep *allClear = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32 bitsPerSample:8
                                                                    samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                     colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    memset(allClear.bitmapData, 0, (size_t)allClear.bytesPerRow * 32);
    NSData *clearFile = [allClear representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CHECK(artForStore(artFromBytes(clearFile)) == nil, "wholly clear isn't: there's no telling it from a draw that did nothing");
}

// Nothing on a worker catches what gets past these: an exception would take the host down, and with no
// row written, it would again each launch that draws this cover.
void testDrawThatRaises() {
    g_context = "a draw that raises";
    RaisingRep *rep = [[RaisingRep alloc] init];
    rep.size = NSMakeSize(64, 64);
    rep.pixelsWide = 64;
    rep.pixelsHigh = 64;
    NSImage *image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];

    CHECK(artForStore(image) == nil, "for the store it gives nil");
    CHECK(artResize(image, 32) == nil, "at a panel's size too");
    CHECK([NSGraphicsContext currentContext] == nil, "and the thread's drawing state is as it was");
    CHECK(artForStore(artFromBytes(opaqueFile(64, 64))) != nil, "so the next cover on this thread draws");
}

}  // namespace

// A flat colour with an opaque square of `opaque` pixels a side in its middle and the rest clear, as PNG bytes.
NSData *flatFile(int side, int opaque, unsigned char r, unsigned char g, unsigned char b) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:side pixelsHigh:side
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    const int from = (side - opaque) / 2;
    for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
            unsigned char *p = rep.bitmapData + y * rep.bytesPerRow + x * 4;
            const bool in = x >= from && x < from + opaque && y >= from && y < from + opaque;
            p[0] = in ? r : 0;
            p[1] = in ? g : 0;
            p[2] = in ? b : 0;
            p[3] = in ? 255 : 0;
        }
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

double hueOf(const WashColor &c) {
    double h = 0;
    simplaylist::palette::toOKLCh(simplaylist::palette::Rgba{c.r, c.g, c.b}, nullptr, nullptr, &h);
    return h;
}

void testAlbumColorsWash() {
    g_context = "album colors";
    NSData *red = flatFile(128, 128, 220, 30, 30);
    NSData *teal = opaqueFile(96, 96);  // a soft picture: valid either way
    NSData *grey = flatFile(64, 64, 128, 128, 128);
    NSData *speck = flatFile(128, 8, 220, 30, 30);  // 8 x 8 opaque of 128: about 2 x 2 of the 32 x 32 samples, under 16
    ArtWash wash;

    setWashWanted(false);
    NSImage *plain = artDecode(red, 64);
    CHECK(plain != nil && !washOf(plain, &wash), "not wanted: no wash");
    CHECK(!washOf(artDecode(teal, 64), nullptr), "not wanted: none for any cover");

    setWashWanted(true);
    CHECK(washWanted(), "wanted reads back");
    NSImage *washed = artDecode(red, 64);
    CHECK(washed != nil && washOf(washed, &wash), "wanted: a coloured cover carries a wash");
    CHECK(samePixels(plain, washed), "the same pixels with and without it");
    double redHue = 0;
    simplaylist::palette::toOKLCh(simplaylist::palette::Rgba{220 / 255.0, 30 / 255.0, 30 / 255.0}, nullptr, nullptr, &redHue);
    const double darkDistance = std::fabs(hueOf(wash.dark) - redHue);
    const double lightDistance = std::fabs(hueOf(wash.light) - redHue);
    CHECK(std::min(darkDistance, 360 - darkDistance) < 8 && std::min(lightDistance, 360 - lightDistance) < 8,
          "both washes at the cover's hue");
    CHECK(wash.dark.topAlpha > 0 && wash.dark.topAlpha <= 0.45 && wash.light.topAlpha > 0 && wash.light.topAlpha <= 0.30,
          "the tops under their caps");
    CHECK(std::fabs(wash.dark.floorAlpha - 0.6 * 0.55 / 0.72 * wash.dark.topAlpha) < 1e-9,
          "the album floor is subdued more than the glow");
    // The glow: a flat cover's cells are its wash's colour, and with floor and glow together at the top it passes.
    const double darkStart = 1 - (1 - wash.dark.topAlpha) / (1 - wash.dark.floorAlpha);
    CHECK(std::fabs(wash.dark.glow[0].r - wash.dark.r) < 0.01 && std::fabs(wash.dark.glow[15].g - wash.dark.g) < 0.01 &&
              std::fabs(wash.dark.glowAlpha - darkStart) < 1e-9 && wash.light.glowAlpha > 0,
          "a flat cover glows in its wash's colour, floor and glow together at the top");
    CHECK(washOf(artDecode(teal, 64), nullptr), "a soft picture carries one too");

    ArtWash neutral;
    CHECK(washOf(artDecode(grey, 64), &neutral), "a grey cover carries a neutral wash");
    CHECK(neutral.dark.topAlpha < wash.dark.topAlpha && std::fabs(neutral.dark.r - neutral.dark.g) < 1e-6,
          "grey, at half the alpha");
    NSImage *small = artDecode(speck, 64);
    CHECK(small != nil && !washOf(small, nullptr), "too few opaque pixels: an invalid palette, no wash");

    // A hit decodes the store's bytes, as a miss does: the same colour.
    ArtKind kind = ArtKind::NoArt;
    NSData *stored = artEncode(artForStore(artFromBytes(red)), &kind);
    ArtWash missWash, hitWash;
    CHECK(washOf(artDecode(stored, 64), &missWash) && washOf(artDecode(stored, 64), &hitWash) &&
              std::memcmp(&missWash, &hitWash, sizeof missWash) == 0,
          "the same bytes give the same wash, bit for bit");

    CHECK(!washOf(nil, &wash), "nil has none");
    CHECK(!washOf([[NSImage alloc] initWithSize:NSMakeSize(4, 4)], &wash), "an image nobody attached one to has none");
    setWashWanted(false);
}

// The cache follows the stored option on every settings change, whoever made it and whether or not a panel heard it:
// the one turn on asks for the clear, a repeat or a turn off for nothing.
void testAlbumColorsFollow() {
    g_context = "album colors follow";
    setWashWanted(false);
    CHECK(!followWashWanted(false), "off and off: nothing");
    CHECK(followWashWanted(true), "off to on: clear");
    CHECK(washWanted(), "on reads back");
    CHECK(!followWashWanted(true), "on again: nothing, so a second change heard clears nothing");
    CHECK(!followWashWanted(false), "on to off: nothing to clear");
    CHECK(!washWanted(), "off reads back");
    CHECK(followWashWanted(true), "on after off: clear once more");
    setWashWanted(false);
}

// A whole PNG of one black bit a pixel: some 55 KB on disk at 100 megapixels, and 400 MB once it is drawn.
NSData *vastFile(int width, int height) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
                                                                 bitsPerSample:1 samplesPerPixel:1 hasAlpha:NO isPlanar:NO
                                                                colorSpaceName:NSDeviceWhiteColorSpace bytesPerRow:0
                                                                  bitsPerPixel:0];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

void testTooLarge() {
    g_context = "a cover of too many pixels";
    bool tooLarge = true;
    CHECK(artFromBytes(vastFile(10000, 10000), &tooLarge) != nil && !tooLarge, "100 megapixels is still a cover");
    NSData *vast = vastFile(10001, 10000);
    CHECK(vast.length > 0 && vast.length < 1000000, "a small file");
    CHECK(artFromBytes(vast, &tooLarge) == nil && tooLarge, "with more isn't, and says why");
    CHECK(artDecode(vast, 128) == nil, "nor to a decode");
    CHECK(artFromBytes([NSData data], &tooLarge) == nil && !tooLarge, "nothing isn't too large");
}

int main() {
    @autoreleasepool {
        testTooLarge();
        testSizes();
        testFormats();
        testHitEqualsMiss();
        testDrawnOneToOne();
        testColourBias();
        testGarbage();
        testWontRender();
        testDrawThatRaises();
        testAlbumColorsWash();
        testAlbumColorsFollow();
    }
    TEST_MAIN_END();
}
