#include "MacImages.h"
#include "Bridge.h"
#include "Services.h"
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <climits>
#include <cmath>
JL_BEGIN
namespace {
constexpr std::int64_t kMostPixels = std::int64_t{1} << 28;        // 1 GB: no cover, and a file of a few bytes can claim it

struct Release { void operator()(CFTypeRef r) const { if (r) CFRelease(r); } };
template <class T> using Owned = std::unique_ptr<std::remove_pointer_t<T>, Release>;

CGColorSpaceRef srgb() {
    static const CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    return space;
}
bool isWhole(const Image& i) {
    return i.width > 0 && i.height > 0 && i.rgba && std::int64_t{i.width} * i.height <= kMostPixels && i.rgba->size() == static_cast<std::size_t>(i.width) * static_cast<std::size_t>(i.height) * 4;
}
Error malformed(const char* what) { return {ErrorKind::Malformed, 0, what}; }

NSData* borrowed(ByteView file) { return [NSData dataWithBytesNoCopy:const_cast<std::uint8_t*>(file.data()) length:file.size() freeWhenDone:NO]; }
Owned<CGImageSourceRef> sourceOf(NSData* d) {
    if (d.length == 0) return nullptr;
    return Owned<CGImageSourceRef>(CGImageSourceCreateWithData((__bridge CFDataRef)d, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCache: @NO}));
}

struct Dimensions { std::int64_t w = 0, h = 0; };                  // upright, as stored: pixels needn't be square
std::optional<Dimensions> dimensions(CGImageSourceRef source) {
    if (!source || CGImageSourceGetCount(source) < 1) return std::nullopt;
    NSDictionary* p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
    Dimensions d{[p[(__bridge NSString*)kCGImagePropertyPixelWidth] longLongValue], [p[(__bridge NSString*)kCGImagePropertyPixelHeight] longLongValue]};
    if (d.w <= 0 || d.h <= 0) return std::nullopt;
    if ([p[(__bridge NSString*)kCGImagePropertyOrientation] intValue] >= 5) std::swap(d.w, d.h);   // 5 to 8 lie on their side
    return d;
}

Image draw(CGImageRef image, int w, int h, CGInterpolationQuality quality, CGColorSpaceRef space) {
    if (!image || w <= 0 || h <= 0 || std::int64_t{w} * h > kMostPixels) return {};
    const auto pixels = std::make_shared<Bytes>(static_cast<std::size_t>(w) * static_cast<std::size_t>(h) * 4);
    const Owned<CGContextRef> context(CGBitmapContextCreate(pixels->data(), static_cast<std::size_t>(w), static_cast<std::size_t>(h), 8, static_cast<std::size_t>(w) * 4, space,
                                                            static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast) | static_cast<std::uint32_t>(kCGBitmapByteOrder32Big)));
    if (!context) return {};
    CGContextSetInterpolationQuality(context.get(), quality);
    CGContextDrawImage(context.get(), CGRectMake(0, 0, w, h), image);
    return {w, h, true, pixels};
}

CGImageRef newImage(const Image& image, CGColorSpaceRef space) CF_RETURNS_RETAINED {
    if (!isWhole(image)) return nullptr;
    const Owned<CGDataProviderRef> provider(CGDataProviderCreateWithCFData((__bridge CFDataRef)data(image.rgba)));
    const auto w = static_cast<std::size_t>(image.width), h = static_cast<std::size_t>(image.height);
    return CGImageCreate(w, h, 8, 32, w * 4, space, static_cast<std::uint32_t>(image.premultiplied ? kCGImageAlphaPremultipliedLast : kCGImageAlphaLast) | static_cast<std::uint32_t>(kCGBitmapByteOrder32Big),
                         provider.get(), nullptr, true, kCGRenderingIntentDefault);
}

// Where a file gives different resolutions across and down, ImageIO shortens one side, as Album Art's and Biography's views show it.
// With some files it doesn't if the source was asked for its properties before: so there is one source for each.
Result<Owned<CGImageRef>> decoded(NSData* file, int maxSide) {
    const auto d = dimensions(sourceOf(file).get());
    if (!d) return malformed("not a picture");
    const std::int64_t own = std::max(d->w, d->h), side = maxSide > 0 ? std::min<std::int64_t>(maxSide, own) : own;
    if (static_cast<double>(d->w) * static_cast<double>(d->h) * std::pow(static_cast<double>(side) / static_cast<double>(own), 2) > static_cast<double>(kMostPixels))
        return Error{ErrorKind::TooLarge, 0, "too many pixels"};
    NSDictionary* options = @{
        (__bridge NSString*)kCGImageSourceCreateThumbnailFromImageAlways: @YES,   // not the small one that a camera puts beside it
        (__bridge NSString*)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (__bridge NSString*)kCGImageSourceShouldCacheImmediately: @YES,
        (__bridge NSString*)kCGImageSourceThumbnailMaxPixelSize: @(side),
    };
    Owned<CGImageRef> image(CGImageSourceCreateThumbnailAtIndex(sourceOf(file).get(), 0, (__bridge CFDictionaryRef)options));
    if (!image) return malformed("the picture can't be decoded");
    return image;
}

class MacImageCodec final : public ImageCodec {
public:
    // The pixels that the file has. decode gives another shape if they aren't square.
    Result<Size> readSize(ByteView file) override {
        @autoreleasepool {
            const auto d = dimensions(sourceOf(borrowed(file)).get());
            if (!d) return malformed("not a picture");
            return Size{static_cast<double>(d->w), static_cast<double>(d->h)};
        }
    }
    // The first picture of the file. Never enlarged; maxSide 0 or less: as long as its own longer side. Of a JPEG that was cut off, what there is.
    Result<Image> decode(ByteView file, int maxSide) override {
        @autoreleasepool {
            const auto image = decoded(borrowed(file), maxSide);
            if (!image) return image.error();
            Image out = drawn(image.value().get());
            if (!out.rgba) return malformed("the picture can't be decoded");
            // A PNG that was cut off comes out like this, and ImageIO calls it complete. A cover is never wholly clear.
            if (isClear(out)) return malformed("there is nothing in the picture");
            return out;
        }
    }
    // Transparent parts come out on white.
    Result<Bytes> encodeJpeg(const Image& image, double quality) override { return encoded(image, NSBitmapImageFileTypeJPEG, @{NSImageCompressionFactor: @(quality >= 0 && quality <= 1 ? quality : quality > 1 ? 1.0 : 0.0)}); }
    Result<Bytes> encodePng(const Image& image) override { return encoded(image, NSBitmapImageFileTypePNG, @{}); }
private:
    static Result<Bytes> encoded(const Image& image, NSBitmapImageFileType type, NSDictionary* properties) {
        @autoreleasepool {
            const Owned<CGImageRef> made(newCGImage(image));
            if (!made) return malformed("the image's size and its pixels don't fit together");
            NSData* d = [[[NSBitmapImageRep alloc] initWithCGImage:made.get()] representationUsingType:type properties:properties];
            if (d.length == 0) return Error{ErrorKind::Failed, 0, "the picture can't be encoded"};
            return bytes(d);
        }
    }
};
}

CGImageRef newCGImage(const Image& image) { return newImage(image, srgb()); }
CGImageRef newDecoded(ByteView file, int maxSide) {
    @autoreleasepool {
        auto image = decoded([NSData dataWithBytes:file.data() length:file.size()], maxSide);   // a copy: the picture may outlive file
        return image ? image.value().release() : nullptr;
    }
}
CGImageRef newPixels(ByteView file) {
    @autoreleasepool {
        NSBitmapImageRep* best = nil;
        for (NSImageRep* r in [NSBitmapImageRep imageRepsWithData:[NSData dataWithBytes:file.data() length:file.size()]])
            if ([r isKindOfClass:NSBitmapImageRep.class] && r.pixelsWide > 0 && r.pixelsHigh > 0 && (!best || static_cast<double>(r.pixelsWide) * r.pixelsHigh > static_cast<double>(best.pixelsWide) * best.pixelsHigh))
                best = static_cast<NSBitmapImageRep*>(r);
        return CGImageRetain(best.CGImage);
    }
}
CGImageRef newDrawn(CGImageRef image, int w, int h, CGColorSpaceRef space) {
    const Image out = draw(image, w, h, kCGInterpolationHigh, space);
    return isClear(out) ? nullptr : newImage(out, space);
}
Image drawn(CGImageRef image, int w, int h) { return draw(image, w, h, kCGInterpolationHigh, srgb()); }
Image drawn(CGImageRef image) {
    if (!image || CGImageGetWidth(image) > INT_MAX || CGImageGetHeight(image) > INT_MAX) return {};
    return draw(image, static_cast<int>(CGImageGetWidth(image)), static_cast<int>(CGImageGetHeight(image)), kCGInterpolationNone, srgb());
}
palette::Palette paletteFromImage(CGImageRef image) { return palette::paletteOf(drawn(image, palette::kSampleSide, palette::kSampleSide)); }
static bool everyAlpha(const Image& image, std::uint8_t is) {
    if (!image.rgba) return false;
    for (std::size_t i = 3; i < image.rgba->size(); i += 4) if ((*image.rgba)[i] != is) return false;
    return true;
}
bool isClear(const Image& image) { return everyAlpha(image, 0); }
bool isOpaque(const Image& image) { return everyAlpha(image, 255); }
std::shared_ptr<ImageCodec> makeImageCodec() { return std::make_shared<MacImageCodec>(); }
JL_END
