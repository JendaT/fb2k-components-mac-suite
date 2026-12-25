//
//  ArtistImage.mm
//  foo_jl_biography_mac
//
//  core's image of an artist as an object, for arrays
//

#import "ArtistImage.h"
#import "Bridge.h"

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
    return [object isKindOfClass:[ArtistImage class]] && _core.url == [object core].url;
}

- (NSUInteger)hash {
    return self.url.hash;
}

@end
