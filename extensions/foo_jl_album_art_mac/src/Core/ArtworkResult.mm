//
//  ArtworkResult.mm
//  foo_jl_album_art_mac
//
//  ArtworkResult implementation
//

#import "ArtworkResult.h"
#import <CommonCrypto/CommonDigest.h>

NSString *const ArtworkFetchErrorDomain = @"com.foobar2000.albumart.fetch";

@implementation ArtworkResult {
    jl::album_art::RemoteArtwork _artwork;
}

- (instancetype)initWithArtwork:(jl::album_art::RemoteArtwork)artwork {
    self = [super init];
    if (self) {
        _artwork = std::move(artwork);
        // The links are absolute strings of NSURLs, which come back as they were
        if (_artwork.thumbnailUrl) _thumbnailURL = [NSURL URLWithString:jl::ns(*_artwork.thumbnailUrl)];
        if (_artwork.fullUrl) _fullResolutionURL = [NSURL URLWithString:jl::ns(*_artwork.fullUrl)];
    }
    return self;
}

- (instancetype)initWithSourceIdentifier:(NSString *)sourceIdentifier
                              sourceName:(NSString *)sourceName
                            thumbnailURL:(NSURL *)thumbnailURL
                       fullResolutionURL:(NSURL *)fullResolutionURL
                              resolution:(CGSize)resolution
                             artworkType:(RemoteArtworkType)artworkType
                               imageHash:(nullable NSString *)imageHash
                                variants:(nullable NSArray<NSString *> *)variants {
    return [self initWithArtwork:{.sourceId = jl::str(sourceIdentifier),
                                  .sourceName = jl::str(sourceName),
                                  .thumbnailUrl = jl::optStr(thumbnailURL.absoluteString),
                                  .fullUrl = jl::optStr(fullResolutionURL.absoluteString),
                                  .resolution = jl::size(resolution),
                                  .type = CoreRemoteType(artworkType),
                                  .imageHash = jl::optStr(imageHash),
                                  .variants = jl::strs(variants)}];
}

- (instancetype)initWithSourceIdentifier:(NSString *)sourceIdentifier
                              sourceName:(NSString *)sourceName
                            thumbnailURL:(NSURL *)thumbnailURL
                       fullResolutionURL:(NSURL *)fullResolutionURL
                              resolution:(CGSize)resolution
                             artworkType:(RemoteArtworkType)artworkType {
    return [self initWithSourceIdentifier:sourceIdentifier
                               sourceName:sourceName
                             thumbnailURL:thumbnailURL
                        fullResolutionURL:fullResolutionURL
                               resolution:resolution
                              artworkType:artworkType
                                imageHash:nil
                                 variants:nil];
}

- (ArtworkResult *)resultWithImageHash:(NSString *)hash {
    jl::album_art::RemoteArtwork copy = _artwork;
    copy.imageHash = jl::optStr(hash);
    return [[ArtworkResult alloc] initWithArtwork:std::move(copy)];
}

- (const jl::album_art::RemoteArtwork &)artwork { return _artwork; }
- (NSString *)sourceIdentifier { return jl::ns(_artwork.sourceId); }
- (NSString *)sourceName { return jl::ns(_artwork.sourceName); }
- (CGSize)resolution { return jl::cg(_artwork.resolution); }
- (RemoteArtworkType)artworkType { return (RemoteArtworkType)_artwork.type; }
- (NSString *)imageHash { return _artwork.imageHash ? jl::ns(*_artwork.imageHash) : nil; }
- (NSArray<NSString *> *)variants { return _artwork.variants.empty() ? nil : jl::ns(_artwork.variants); }
- (NSString *)resolutionDescription { return jl::ns(_artwork.resolutionText()); }
- (NSString *)typeDescription { return jl::ns(_artwork.typeText()); }

- (NSString *)description {
    return [NSString stringWithFormat:@"<ArtworkResult: %@ %@ from %@ [%@]>",
            RemoteArtworkTypeDisplayName(self.artworkType),
            self.resolutionDescription,
            self.sourceName,
            self.imageHash ?: @"no hash"];
}

- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[ArtworkResult class]] && _artwork == ((ArtworkResult *)object)->_artwork;
}

- (NSUInteger)hash {
    if (_artwork.imageHash) {
        return self.imageHash.hash;
    }
    return self.fullResolutionURL.hash;
}

@end

#pragma mark - Hash Utility

NSString *ArtworkImageHash(NSData *imageData) {
    if (!imageData || imageData.length == 0) {
        return nil;
    }

    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(imageData.bytes, (CC_LONG)imageData.length, hash);

    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", hash[i]];
    }

    return [hex copy];
}
