//
//  ArtistGalleryData.mm
//  foo_jl_biography_mac
//
//  core's gallery as an object, and as the archive in a saved gallery's file
//

#import "ArtistGalleryData.h"
#import "Bridge.h"

using jl::biography::ArtistGallery;

@implementation ArtistGalleryData {
    ArtistGallery _core;
}

- (instancetype)initWithCore:(ArtistGallery)gallery {
    self = [super init];
    if (self) {
        _core = std::move(gallery);
        NSMutableArray<ArtistImage *> *images = [NSMutableArray arrayWithCapacity:_core.images.size()];
        for (const auto &image : _core.images) [images addObject:[[ArtistImage alloc] initWithCore:image]];
        _images = [images copy];
    }
    return self;
}

- (const ArtistGallery &)core {
    return _core;
}

- (NSString *)artistName {
    return jl::ns(_core.artistName);
}

- (BOOL)isEmpty {
    return self.images.count == 0;
}

- (NSUInteger)imageCount {
    return self.images.count;
}

#pragma mark - NSSecureCoding

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.artistName forKey:@"artistName"];
    [coder encodeObject:_core.mbid ? jl::ns(*_core.mbid) : nil forKey:@"mbid"];
    [coder encodeObject:self.images forKey:@"images"];
    [coder encodeObject:[NSDate dateWithTimeIntervalSince1970:jl::unixSeconds(_core.fetchedAt)] forKey:@"fetchedAt"];
    [coder encodeBool:_core.fromCache forKey:@"isFromCache"];
    [coder encodeBool:_core.stale forKey:@"isStale"];
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder {
    NSString *artistName = [coder decodeObjectOfClass:[NSString class] forKey:@"artistName"];
    if (!artistName) return nil;

    ArtistGallery gallery{.artistName = jl::str(artistName)};
    gallery.mbid = jl::optStr([coder decodeObjectOfClass:[NSString class] forKey:@"mbid"]);

    NSSet *allowedClasses = [NSSet setWithObjects:[NSArray class], [ArtistImage class], nil];
    NSArray<ArtistImage *> *images = [coder decodeObjectOfClasses:allowedClasses forKey:@"images"];
    std::vector<jl::biography::ArtistImage> found;
    for (ArtistImage *image in images) found.push_back(image.core);
    jl::biography::addImages(gallery.images, found);

    NSDate *fetchedAt = [coder decodeObjectOfClass:[NSDate class] forKey:@"fetchedAt"] ?: [NSDate date];
    gallery.fetchedAt = jl::fromUnixSeconds(fetchedAt.timeIntervalSince1970);
    gallery.fromCache = [coder decodeBoolForKey:@"isFromCache"];
    gallery.stale = [coder decodeBoolForKey:@"isStale"];

    return [self initWithCore:std::move(gallery)];
}

@end
