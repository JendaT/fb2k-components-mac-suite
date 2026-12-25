//
//  ArtworkEmbedController.mm
//  foo_jl_album_art_mac
//
//  The image as JPEG, the hints of the save dialog and the errors as NSError;
//  the rules and the writing are in core/album_art
//

#import "ArtworkEmbedController.h"
#import "RemoteArtworkTypes.h"
#include "Bridge.h"
#include "album_art/fb2k/ArtworkEmbed.h"

using jl::album_art::EmbedOutcome;

static_assert(ArtworkEmbedResultSuccess == (NSInteger)EmbedOutcome::Embedded &&
              ArtworkEmbedResultFileNotWritable == (NSInteger)EmbedOutcome::FileNotWritable &&
              ArtworkEmbedResultFormatNotSupported == (NSInteger)EmbedOutcome::FormatNotSupported &&
              ArtworkEmbedResultEncodeFailed == (NSInteger)EmbedOutcome::EncodeFailed &&
              ArtworkEmbedResultSDKError == (NSInteger)EmbedOutcome::SdkError);

static ArtworkEmbedResult ResultOfReport(const jl::album_art::EmbedReport &report, NSError **error) {
    if (error && report.outcome != EmbedOutcome::Embedded) {
        *error = [NSError errorWithDomain:ArtworkFetchErrorDomain
                                     code:ArtworkFetchErrorEmbedFailed
                                 userInfo:@{NSLocalizedDescriptionKey: jl::ns(report.message)}];
    }
    return (ArtworkEmbedResult)report.outcome;
}

@implementation ArtworkEmbedController

+ (BOOL)formatSupportsEmbedding:(TrackMetadata *)metadata {
    return metadata && jl::album_art::formatTakesArtwork(metadata.info.file);
}

/// UI hint only - the writability half can go stale before the write, so
/// -embedImage: does not gate on it and reports the SDK's own I/O error.
+ (BOOL)canEmbedArtworkForTrack:(TrackMetadata *)metadata {
    if (![self formatSupportsEmbedding:metadata]) {
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    return [fm isWritableFileAtPath:metadata.fileURL.path];
}

+ (ArtworkEmbedResult)embedImage:(NSImage *)image
                     artworkType:(RemoteArtworkType)artworkType
                        metadata:(TrackMetadata *)metadata
                           error:(NSError * _Nullable *)error {
    const std::optional<std::string> file = metadata ? metadata.info.file : std::nullopt;
    if (const auto refusal = jl::album_art::embedRefusal(file)) return ResultOfReport(*refusal, error);

    NSData *jpegData = [self jpegDataFromImage:image quality:jl::album_art::kEmbedJpegQuality];
    if (!jpegData) return ResultOfReport(jl::album_art::embedNotEncoded(), error);

    // The path as NSURL writes it, which decomposes the characters
    const char *path = [metadata.fileURL.path UTF8String];
    const auto report = jl::album_art::embedArtwork(path ? path : "", CoreRemoteType(artworkType),
                                                    {static_cast<const uint8_t *>(jpegData.bytes), jpegData.length});
    if (report.outcome == EmbedOutcome::Embedded) {
        NSLog(@"[AlbumArt] Embedded %@ artwork in %@",
              RemoteArtworkTypeDisplayName(artworkType),
              metadata.fileURL.lastPathComponent);
    }
    return ResultOfReport(report, error);
}

#pragma mark - Image Conversion

+ (NSData *)jpegDataFromImage:(NSImage *)image quality:(CGFloat)quality {
    NSBitmapImageRep *rep = nil;

    // Try to get existing bitmap rep
    for (NSImageRep *imageRep in image.representations) {
        if ([imageRep isKindOfClass:[NSBitmapImageRep class]]) {
            rep = (NSBitmapImageRep *)imageRep;
            break;
        }
    }

    // Create bitmap rep if needed
    if (!rep) {
        NSSize size = image.size;
        if (size.width <= 0 || size.height <= 0) return nil;

        rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                      pixelsWide:(NSInteger)size.width
                                                      pixelsHigh:(NSInteger)size.height
                                                   bitsPerSample:8
                                                 samplesPerPixel:4
                                                        hasAlpha:YES
                                                        isPlanar:NO
                                                  colorSpaceName:NSCalibratedRGBColorSpace
                                                     bytesPerRow:0
                                                    bitsPerPixel:0];

        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext setCurrentContext:context];
        [image drawInRect:NSMakeRect(0, 0, size.width, size.height)
                 fromRect:NSZeroRect
                operation:NSCompositingOperationCopy
                 fraction:1.0];
        [NSGraphicsContext restoreGraphicsState];
    }

    NSDictionary *props = @{NSImageCompressionFactor: @(quality)};
    return [rep representationUsingType:NSBitmapImageFileTypeJPEG properties:props];
}

@end
