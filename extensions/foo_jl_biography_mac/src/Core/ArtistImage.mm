//
//  ArtistImage.mm
//  foo_jl_biography_mac
//
//  core's image of an artist as an object, for arrays
//

#import "ArtistImage.h"
#import "Bridge.h"
#include "biography/GalleryStrip.h"

using CoreImage = jl::biography::ArtistImage;

@implementation ArtistImage {
    CoreImage _core;
}

- (instancetype)initWithCore:(CoreImage)image {
    self = [super init];
    if (self) {
        _core = std::move(image);
        _url = [NSURL URLWithString:jl::ns(_core.url)];
    }
    return self;
}

- (const CoreImage &)core {
    return _core;
}

- (NSURL *)bestThumbnailURL {
    return [NSURL URLWithString:jl::ns(_core.bestThumbnailUrl())];
}

- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[ArtistImage class]] && _core == [object core];
}

- (NSUInteger)hash {
    return self.url.hash;
}

@end

BOOL BiographyNeedsLightGround(NSImage *logo) {
    constexpr std::size_t kSide = 32;
    std::array<std::uint8_t, kSide * kSide * 4> pixels{};
    CGImageRef image = [logo CGImageForProposedRect:NULL context:nil hints:nil];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels.data(), kSide, kSide, 8, kSide * 4, space, static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), image);
    CGContextRelease(context);
    return jl::biography::needsLightGround(pixels);
}
