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

Owned<CGImageSourceRef> sourceOf(ByteView file) {
    if (file.empty()) return nullptr;
    NSData* d = [NSData dataWithBytesNoCopy:const_cast<std::uint8_t*>(file.data()) length:file.size() freeWhenDone:NO];   // used only as long as file lives
    return Owned<CGImageSourceRef>(CGImageSourceCreateWithData((__bridge CFDataRef)d, (__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCache: @NO}));
}

struct Dimensions { std::int64_t w = 0, h = 0; };                  // upright
std::optional<Dimensions> dimensions(CGImageSourceRef source) {
    if (!source || CGImageSourceGetCount(source) < 1) return std::nullopt;
    NSDictionary* p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
    Dimensions d{[p[(__bridge NSString*)kCGImagePropertyPixelWidth] longLongValue], [p[(__bridge NSString*)kCGImagePropertyPixelHeight] longLongValue]};
    if (d.w <= 0 || d.h <= 0) return std::nullopt;
    if ([p[(__bridge NSString*)kCGImagePropertyOrientation] intValue] >= 5) std::swap(d.w, d.h);   // 5 to 8 lie on their side
    return d;
}

Image draw(CGImageRef image, int w, int h, CGInterpolationQuality quality) {
    if (!image || w <= 0 || h <= 0 || std::int64_t{w} * h > kMostPixels) return {};
    const auto pixels = std::make_shared<Bytes>(static_cast<std::size_t>(w) * static_cast<std::size_t>(h) * 4);
    const Owned<CGContextRef> context(CGBitmapContextCreate(pixels->data(), static_cast<std::size_t>(w), static_cast<std::size_t>(h), 8, static_cast<std::size_t>(w) * 4, srgb(),
                                                            static_cast<std::uint32_t>(kCGImageAlphaPremultipliedLast) | static_cast<std::uint32_t>(kCGBitmapByteOrder32Big)));
    if (!context) return {};
    CGContextSetInterpolationQuality(context.get(), quality);
    CGContextDrawImage(context.get(), CGRectMake(0, 0, w, h), image);
    return {w, h, true, pixels};
}

class MacImageCodec final : public ImageCodec {
public:
    Result<Size> readSize(ByteView file) override {
        @autoreleasepool {
            const auto d = dimensions(sourceOf(file).get());
            if (!d) return malformed("not a picture");
            return Size{static_cast<double>(d->w), static_cast<double>(d->h)};
        }
    }
    // The first picture of the file. Never enlarged; maxSide 0 or less: its own size. Of a JPEG that was cut off, what there is.
    Result<Image> decode(ByteView file, int maxSide) override {
        @autoreleasepool {
            const auto source = sourceOf(file);
            const auto d = dimensions(source.get());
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
            const Owned<CGImageRef> image(CGImageSourceCreateThumbnailAtIndex(source.get(), 0, (__bridge CFDictionaryRef)options));
            Image out = drawn(image.get());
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

CGImageRef newCGImage(const Image& image) {
    if (!isWhole(image)) return nullptr;
    const Owned<CGDataProviderRef> provider(CGDataProviderCreateWithCFData((__bridge CFDataRef)data(image.rgba)));
    const auto w = static_cast<std::size_t>(image.width), h = static_cast<std::size_t>(image.height);
    return CGImageCreate(w, h, 8, 32, w * 4, srgb(), static_cast<std::uint32_t>(image.premultiplied ? kCGImageAlphaPremultipliedLast : kCGImageAlphaLast) | static_cast<std::uint32_t>(kCGBitmapByteOrder32Big),
                         provider.get(), nullptr, true, kCGRenderingIntentDefault);
}
Image drawn(CGImageRef image, int w, int h) { return draw(image, w, h, kCGInterpolationHigh); }
Image drawn(CGImageRef image) {
    if (!image || CGImageGetWidth(image) > INT_MAX || CGImageGetHeight(image) > INT_MAX) return {};
    return draw(image, static_cast<int>(CGImageGetWidth(image)), static_cast<int>(CGImageGetHeight(image)), kCGInterpolationNone);
}
static bool everyAlpha(const Image& image, std::uint8_t is) {
    if (!image.rgba) return false;
    for (std::size_t i = 3; i < image.rgba->size(); i += 4) if ((*image.rgba)[i] != is) return false;
    return true;
}
bool isClear(const Image& image) { return everyAlpha(image, 0); }
bool isOpaque(const Image& image) { return everyAlpha(image, 255); }
std::shared_ptr<ImageCodec> makeImageCodec() { return std::make_shared<MacImageCodec>(); }
JL_END
