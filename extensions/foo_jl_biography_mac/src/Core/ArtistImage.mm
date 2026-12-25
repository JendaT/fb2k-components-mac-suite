//
//  ArtistImage.mm
//  foo_jl_biography_mac
//
//  core's image of an artist as an object, for arrays and for the archives of saved galleries, which name this class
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

#pragma mark - NSSecureCoding

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.url forKey:@"url"];
    [coder encodeObject:_core.thumbnailUrl ? [NSURL URLWithString:jl::ns(*_core.thumbnailUrl)] : nil forKey:@"thumbnailURL"];
    [coder encodeInteger:static_cast<NSInteger>(_core.type) forKey:@"imageType"];
    [coder encodeInteger:static_cast<NSInteger>(_core.source) forKey:@"source"];
    [coder encodeInteger:_core.likes forKey:@"likes"];
    [coder encodeDouble:_core.originalSize.w forKey:@"originalWidth"];
    [coder encodeDouble:_core.originalSize.h forKey:@"originalHeight"];
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder {
    NSURL *url = [coder decodeObjectOfClass:[NSURL class] forKey:@"url"];
    if (!url) return nil;
    NSURL *thumbnailURL = [coder decodeObjectOfClass:[NSURL class] forKey:@"thumbnailURL"];

    return [self initWithCore:{
        .url = jl::str(url.absoluteString),
        .thumbnailUrl = jl::optStr(thumbnailURL.absoluteString),
        .type = static_cast<jl::biography::ArtistImageType>([coder decodeIntegerForKey:@"imageType"]),
        .source = static_cast<jl::biography::BiographySource>([coder decodeIntegerForKey:@"source"]),
        .likes = [coder decodeIntegerForKey:@"likes"],
        .originalSize = {[coder decodeDoubleForKey:@"originalWidth"], [coder decodeDoubleForKey:@"originalHeight"]},
    }];
}

@end
