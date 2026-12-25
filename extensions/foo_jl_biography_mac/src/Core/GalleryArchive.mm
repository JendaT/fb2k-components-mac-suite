//
//  GalleryArchive.mm
//  foo_jl_biography_mac
//

#import "GalleryArchive.h"
#import "ArtistGalleryData.h"
#import "Bridge.h"

JL_COMPONENT_BEGIN(biography)
namespace {
std::optional<ArtistGallery> read(ByteView file) {
    @autoreleasepool {
        @try {
            NSError *error = nil;
            NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:[NSData dataWithBytes:file.data() length:file.size()]
                                                                                        error:&error];
            if (error) return std::nullopt;
            unarchiver.requiresSecureCoding = YES;
            ArtistGalleryData *gallery = [unarchiver decodeObjectOfClass:[ArtistGalleryData class] forKey:NSKeyedArchiveRootObjectKey];
            [unarchiver finishDecoding];
            if (!gallery) return std::nullopt;
            return [gallery core];
        } @catch (NSException *) {
            return std::nullopt;
        }
    }
}

Bytes write(const ArtistGallery& gallery) {
    @autoreleasepool {
        NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
        [archiver encodeObject:[[ArtistGalleryData alloc] initWithCore:gallery] forKey:NSKeyedArchiveRootObjectKey];
        [archiver finishEncoding];
        return bytes(archiver.encodedData);
    }
}
}

GalleryFormat galleryArchive() { return {read, write}; }
JL_COMPONENT_END
