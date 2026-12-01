//
//  ArtImage.mm
//  foo_simplaylist_mac
//
//  See ArtImage.h.
//

#import "ArtImage.h"
#import "ArtWash.h"

namespace simplaylist::art {

namespace {

// Pixel dimensions of the largest representation, or NSZeroSize if none of the
// representations report usable pixel counts.
//
// NSImage.size is in *points*: it is the pixel count divided by the DPI recorded
// in the file's metadata. A cover with huge pixel dimensions and an absurd DPI
// therefore reports a sub-pixel size, which used to produce a zero-size resize
// target and send the full-resolution image onward — precisely the case the
// byte budget exists to prevent. Pixels are the quantity that determines both
// the decode cost and the resident bytes, so scale against them.
NSSize LargestPixelSize(NSImage *image) {
    NSSize best = NSZeroSize;
    for (NSImageRep *rep in image.representations) {
        if (rep.pixelsWide <= 0 || rep.pixelsHigh <= 0) continue;  // vector rep
        if ((CGFloat)rep.pixelsWide * rep.pixelsHigh > best.width * best.height) {
            best = NSMakeSize(rep.pixelsWide, rep.pixelsHigh);
        }
    }
    return best;
}

// The size to work from: pixels, or for genuine vector art (rare for cover art) the
// point size. NSZeroSize for degenerate metadata, with nothing sane to render.
NSSize SourceSize(NSImage *source) {
    NSSize size = LargestPixelSize(source);
    if (size.width <= 0 || size.height <= 0) size = source.size;
    if (size.width <= 0 || size.height <= 0) return NSZeroSize;
    return size;
}

// Whether a draw left any mark. A source cut short can report its size and then draw nothing at all, with no
// error anywhere: a PNG cut in its first data chunk, a JPEG cut just after its headers. A cover is never wholly clear, and
// this stops at its first pixel with anything in it.
bool DrewAnything(NSBitmapImageRep *rep) {
    const NSInteger alphaAt = (rep.bitmapFormat & NSBitmapFormatAlphaFirst) ? 0 : 3;
    const unsigned char *row = rep.bitmapData;
    if (!row) return false;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++, row += rep.bytesPerRow) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            if (row[x * 4 + alphaAt] != 0) return true;
        }
    }
    return false;
}

// Every failure path here fails *closed*: returning the source image instead would
// hand back a full-resolution decode that the caller believes is capped, which
// defeats the cache's byte budget.
//
// Always renders into a fresh bitmap rep, even when no downscale is needed, so the
// JPEG/PNG decode cost is paid here off main instead of on the main thread at first draw.
NSImage *RenderToBitmap(NSImage *source, NSSize newSize) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)newSize.width
                      pixelsHigh:(NSInteger)newSize.height
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    // Allocation can fail on hostile/huge decoded images; passing nil onward
    // would raise on a background queue thread.
    if (!rep) return nil;
    rep.size = newSize;

    // The source's first real draw, which forces a lazy decode and can raise. Whichever way it goes, the
    // worker's thread gets its drawing state back. The callers have the catch.
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        if (!ctx) return nil;
        [NSGraphicsContext setCurrentContext:ctx];
        ctx.imageInterpolation = NSImageInterpolationHigh;
        [source drawInRect:NSMakeRect(0, 0, newSize.width, newSize.height)
                  fromRect:NSZeroRect
                 operation:NSCompositingOperationSourceOver
                  fraction:1.0];
    } @finally {
        [NSGraphicsContext restoreGraphicsState];
    }

    if (!DrewAnything(rep)) return nil;

    NSImage *resizedImage = [[NSImage alloc] initWithSize:newSize];
    [resizedImage addRepresentation:rep];
    return resizedImage;
}

bool IsOpaque(NSBitmapImageRep *rep) {
    if (!rep.hasAlpha) return true;
    if (rep.samplesPerPixel != 4 || rep.bitsPerSample != 8 || rep.isPlanar) return false;
    const NSInteger alphaAt = (rep.bitmapFormat & NSBitmapFormatAlphaFirst) ? 0 : 3;
    const unsigned char *row = rep.bitmapData;
    if (!row) return false;
    for (NSInteger y = 0; y < rep.pixelsHigh; y++, row += rep.bytesPerRow) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            if (row[x * 4 + alphaAt] != 255) return false;
        }
    }
    return true;
}

}  // namespace

NSImage *artResize(NSImage *source, CGFloat maxSize) {
    @try {
        const NSSize size = SourceSize(source);
        if (size.width <= 0) return nil;
        return RenderToBitmap(source, NSMakeSize(MAX(1.0, round(MIN(size.width, maxSize))),
                                                 MAX(1.0, round(MIN(size.height, maxSize)))));
    } @catch (NSException *) {
        return nil;
    }
}

NSImage *artForStore(NSImage *source) {
    @try {
        const NSSize size = SourceSize(source);
        if (size.width <= 0) return nil;
        const CGFloat scale = MIN(1.0, kArtStorePixels / MAX(size.width, size.height));
        return RenderToBitmap(source, NSMakeSize(MAX(1.0, round(size.width * scale)), MAX(1.0, round(size.height * scale))));
    } @catch (NSException *) {
        return nil;
    }
}

NSData *artEncode(NSImage *resized, ArtKind *kindOut) {
    @try {
        NSBitmapImageRep *rep = nil;
        for (NSImageRep *candidate in resized.representations) {
            if ([candidate isKindOfClass:[NSBitmapImageRep class]]) {
                rep = (NSBitmapImageRep *)candidate;
                break;
            }
        }
        if (!rep) return nil;
        const bool opaque = IsOpaque(rep);
        NSData *encoded = opaque ? [rep representationUsingType:NSBitmapImageFileTypeJPEG
                                                     properties:@{NSImageCompressionFactor: @0.9}]
                                 : [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (encoded.length == 0) return nil;
        if (kindOut) *kindOut = opaque ? ArtKind::Jpeg : ArtKind::Png;
        return encoded;
    } @catch (NSException *) {
        return nil;
    }
}

NSImage *artFromBytes(NSData *bytes) {
    @try {
        return bytes.length > 0 ? [[NSImage alloc] initWithData:bytes] : nil;
    } @catch (NSException *) {
        return nil;
    }
}

NSImage *artDecode(NSData *payload, CGFloat maxSize) {
    NSImage *source = artFromBytes(payload);
    NSImage *decoded = source ? artResize(source, maxSize) : nil;
    // Album colours (ArtWash.h): only while the option is on, from the pixels just drawn, before anyone else has the
    // image. Core Graphics converts the rep's calibrated RGB into the palette's sRGB sample. No pixel changes.
    if (decoded && washWanted()) {
        @try {
            for (NSImageRep *rep in decoded.representations) {
                if (![rep isKindOfClass:[NSBitmapImageRep class]]) continue;
                const palette::Palette colours = palette::paletteFromImage(((NSBitmapImageRep *)rep).CGImage);
                if (colours.valid) attachWash(decoded, washFromPalette(colours));
                break;
            }
        } @catch (NSException *) {
            // The cover still shows, with no wash.
        }
    }
    return decoded;
}

}  // namespace simplaylist::art
