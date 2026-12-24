//
//  HeroRenderTests.mm
//  foo_jl_album_art_mac
//
//  Offscreen renders of the Hero view, for review only: nothing here gates the
//  build. ./Scripts/run_tests.sh --renders builds and runs it (the Tests/*.mm
//  glob doesn't reach this folder) and writes PNGs to build/tests/renders, or
//  to $ALBUMART_RENDER_DIR.
//
//  Each case puts an AlbumArtHeroView in a borderless window that is never
//  ordered in (nothing reaches the screen), lets AppKit draw it, and
//  composites the window's layer tree with CARenderer into a Metal texture,
//  as the window server would: layer contents, shadows and the backdrop's
//  baked fade included. The covers are drawn here in code; they go through
//  the real pipeline (PNG bytes, createHeroImage at 2048 and 256, the palette,
//  both backdrops). Each cover has a small white square in its top-left
//  corner, so an upside-down or mirrored cover shows at once.
//
//  Cases: 220x300 (a sidebar), 440x560 (a middle-column page) and 1100x640 (a
//  wide page), dark and light; three images with the arrows and dots; a
//  track without art; no track; a portrait cover; inside a shell slot.
//

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>

#import "../../src/UI/AlbumArtHeroView.h"
#include "../../src/Core/ArtPaletteImage.h"
#include "../../src/Core/HeroBackdropImage.h"
#include "../../src/Core/HeroImage.h"
#include "album_art/HeroImageSizes.h"

#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

using namespace albumart_hero;
using namespace jl::album_art;
namespace pal = jl::palette;

namespace {

NSString *g_outDir = nil;
int g_written = 0, g_failed = 0;

CGContextRef makeContext(size_t w, size_t h) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, w * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    return ctx;
}

void fillGradient(CGContextRef ctx, size_t w, size_t h, const CGFloat top[4], const CGFloat bottom[4]) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGFloat comps[8] = {bottom[0], bottom[1], bottom[2], bottom[3], top[0], top[1], top[2], top[3]};
    const CGFloat locs[2] = {0, 1};
    CGGradientRef g = CGGradientCreateWithColorComponents(srgb, comps, locs, 2);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, 0), CGPointMake(0, h), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(srgb);
}

// The orientation marker: a white square in the top-left corner (CG's y is up).
void marker(CGContextRef ctx, size_t w, size_t h) {
    const CGFloat s = w / 14.0;
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextFillRect(ctx, CGRectMake(s * 0.6, h - s * 1.6, s, s));
}

// A night sky: deep blue to violet, stars, a warm planet and a magenta band.
CGImageRef coverNight(size_t side) {
    CGContextRef ctx = makeContext(side, side);
    const CGFloat top[4] = {0.10, 0.06, 0.28, 1}, bottom[4] = {0.03, 0.02, 0.08, 1};
    fillGradient(ctx, side, side, top, bottom);
    unsigned seed = 7;
    for (int i = 0; i < 260; ++i) {
        seed = seed * 1103515245u + 12345u;
        const CGFloat x = (seed >> 8) % side;
        seed = seed * 1103515245u + 12345u;
        const CGFloat y = (seed >> 8) % side;
        const CGFloat r = 0.6 + ((seed >> 4) % 10) / 8.0;
        CGContextSetRGBFillColor(ctx, 1, 1, 1, 0.5 + ((seed >> 3) % 50) / 100.0);
        CGContextFillEllipseInRect(ctx, CGRectMake(x, y, r, r));
    }
    CGContextSetRGBFillColor(ctx, 0.95, 0.62, 0.15, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(side * 0.32, side * 0.30, side * 0.36, side * 0.36));
    CGContextSetRGBFillColor(ctx, 0.92, 0.25, 0.80, 0.85);
    CGContextFillRect(ctx, CGRectMake(0, side * 0.78, side, side * 0.07));
    marker(ctx, side, side);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// Teal and sand stripes.
CGImageRef coverStripes(size_t side) {
    CGContextRef ctx = makeContext(side, side);
    for (int i = 0; i < 8; ++i) {
        if (i % 2) {
            CGContextSetRGBFillColor(ctx, 0.05, 0.50, 0.55, 1);
        } else {
            CGContextSetRGBFillColor(ctx, 0.93, 0.85, 0.66, 1);
        }
        CGContextFillRect(ctx, CGRectMake(0, side * i / 8.0, side, side / 8.0 + 1));
    }
    CGContextSetRGBFillColor(ctx, 0.85, 0.30, 0.20, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(side * 0.55, side * 0.15, side * 0.3, side * 0.3));
    marker(ctx, side, side);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// A disc on near-black.
CGImageRef coverDisc(size_t side) {
    CGContextRef ctx = makeContext(side, side);
    CGContextSetRGBFillColor(ctx, 0.06, 0.06, 0.07, 1);
    CGContextFillRect(ctx, CGRectMake(0, 0, side, side));
    CGContextSetRGBFillColor(ctx, 0.75, 0.76, 0.80, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(side * 0.08, side * 0.08, side * 0.84, side * 0.84));
    CGContextSetRGBFillColor(ctx, 0.20, 0.45, 0.95, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(side * 0.30, side * 0.30, side * 0.40, side * 0.40));
    CGContextSetRGBFillColor(ctx, 0.06, 0.06, 0.07, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(side * 0.46, side * 0.46, side * 0.08, side * 0.08));
    marker(ctx, side, side);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

// A portrait photo-like cover: warm sunset gradient and a dark hill.
CGImageRef coverPortrait(size_t w, size_t h) {
    CGContextRef ctx = makeContext(w, h);
    const CGFloat top[4] = {0.98, 0.55, 0.30, 1}, bottom[4] = {0.55, 0.12, 0.35, 1};
    fillGradient(ctx, w, h, top, bottom);
    CGContextSetRGBFillColor(ctx, 0.12, 0.06, 0.12, 1);
    CGContextFillEllipseInRect(ctx, CGRectMake(-w * 0.3, -h * 0.25, w * 1.6, h * 0.55));
    marker(ctx, w, h);
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

CFDataRef pngBytes(CGImageRef image) {
    CFMutableDataRef data = CFDataCreateMutable(kCFAllocatorDefault, 0);
    CGImageDestinationRef dest = CGImageDestinationCreateWithData(data, CFSTR("public.png"), 1, nullptr);
    CGImageDestinationAddImage(dest, image, nullptr);
    CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return data;
}

// The controller's decode, from bytes: the cover at 2048 and, for the start
// image, the palette and backdrops from the 256 px thumbnail.
struct Decoded {
    AlbumArtHeroArt *art = nil;
    AlbumArtHeroImage *cover = nil;
};

Decoded decode(CGImageRef source, bool withArt) {
    Decoded d;
    CFDataRef bytes = pngBytes(source);
    CGImageRef display = createHeroImage(bytes, kHeroDisplayPixels);
    d.cover = [[AlbumArtHeroImage alloc] initWithImage:display];
    if (withArt) {
        CGImageRef thumb = createHeroImage(bytes, kHeroThumbPixels);
        const pal::Palette p = albumart::paletteFromImage(thumb);
        CGImageRef dark = createHeroBackdrop(thumb, p.dark);
        CGImageRef light = createHeroBackdrop(thumb, p.light);
        d.art = [[AlbumArtHeroArt alloc] initWithPalette:p backdropDark:dark backdropLight:light];
        CGImageRelease(dark);
        CGImageRelease(light);
        CGImageRelease(thumb);
    }
    CGImageRelease(display);
    CFRelease(bytes);
    return d;
}

void commitWindow(NSWindow *window) {
    [window.contentView layoutSubtreeIfNeeded];
    [window displayIfNeeded];
    [CATransaction flush];
}

// root's layer tree as the window server composites it, at a point a pixel,
// row 0 at the top, premultiplied RGBA.
std::vector<uint8_t> composited(NSView *root) {
    static id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    static id<MTLCommandQueue> queue = [device newCommandQueue];
    const int width = (int)NSWidth(root.bounds), height = (int)NSHeight(root.bounds);
    if (!device || !queue || width <= 0 || height <= 0) return {};
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                          width:(NSUInteger)width
                                                                                         height:(NSUInteger)height
                                                                                      mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    descriptor.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    CARenderer *renderer = [CARenderer rendererWithMTLTexture:texture options:@{kCARendererMetalCommandQueue : queue}];
    renderer.layer = root.layer;
    renderer.bounds = CGRectMake(0, 0, width, height);
    [CATransaction flush];
    [renderer beginFrameAtTime:CACurrentMediaTime() timeStamp:nullptr];
    [renderer addUpdateRect:renderer.bounds];
    [renderer render];
    [renderer endFrame];
    renderer.layer = nil;
    id<MTLCommandBuffer> after = [queue commandBuffer];
    [after commit];
    [after waitUntilCompleted];
    const size_t rowBytes = (size_t)width * 4;
    std::vector<uint8_t> upward((size_t)height * rowBytes), out((size_t)height * rowBytes);
    [texture getBytes:upward.data()
          bytesPerRow:rowBytes
           fromRegion:MTLRegionMake2D(0, 0, (NSUInteger)width, (NSUInteger)height)
          mipmapLevel:0];
    for (int y = 0; y < height; y++) {
        std::copy_n(upward.data() + (size_t)(height - 1 - y) * rowBytes, rowBytes, out.data() + (size_t)y * rowBytes);
    }
    return out;
}

bool writePNG(const std::vector<uint8_t> &rgba, int w, int h, NSString *name) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate((void *)rgba.data(), w, h, 8, (size_t)w * 4, srgb,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
    CGColorSpaceRelease(srgb);
    if (!ctx) return false;
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSURL *url = [NSURL fileURLWithPath:[g_outDir stringByAppendingPathComponent:name]];
    CGImageDestinationRef dest =
        CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, nullptr);
    if (!dest) {
        CGImageRelease(image);
        return false;
    }
    CGImageDestinationAddImage(dest, image, nullptr);
    const bool ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(image);
    return ok;
}

struct Case {
    NSString *name;
    CGFloat width, height;
    bool dark;
    int images = 1;           // 0: a track without art; -1: no track
    bool hover = false;       // arrows shown
    bool portrait = false;
    bool shell = false;       // inside a JL Shell slot (transparent without art)
    NSString *title = @"Midnight Signal";
    NSString *artist = @"Example Artist";
    NSString *album = @"Synthetic Album";
};

void render(const Case &c) {
    @autoreleasepool {
        // A window behind the hero, so a transparent hero shows what's under it.
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, c.width, c.height)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        window.appearance = [NSAppearance appearanceNamed:c.dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, c.width, c.height)];
        root.wantsLayer = YES;
        root.layer.backgroundColor =
            (c.dark ? [NSColor colorWithWhite:0.12 alpha:1] : [NSColor colorWithWhite:0.93 alpha:1]).CGColor;
        window.contentView = root;

        AlbumArtHeroView *hero = [[AlbumArtHeroView alloc] initWithFrame:root.bounds];
        hero.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        hero.inShellSlot = c.shell;
        [root addSubview:hero];

        if (c.images < 0) {
            [hero showNoTrackWithTransition:AlbumArtHeroTransitionNone];
        } else if (c.images == 0) {
            [hero setTitle:c.title artist:c.artist album:c.album];
            [hero showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
        } else {
            CGImageRef source = c.portrait ? coverPortrait(600, 900) : coverNight(1200);
            const Decoded d = decode(source, true);
            CGImageRelease(source);
            [hero setTitle:c.title artist:c.artist album:c.album];
            NSArray<NSString *> *names = @[ @"Front Cover", @"Back Cover", @"Disc" ];
            [hero setPageNames:[names subarrayWithRange:NSMakeRange(0, (NSUInteger)std::min(3, c.images))] current:0];
            [hero showArt:d.art cover:d.cover transition:AlbumArtHeroTransitionNone];
            if (c.hover) [hero setPointerOverCoverForReview:YES];
        }
        commitWindow(window);
        const std::vector<uint8_t> px = composited(root);
        if (px.empty()) {
            printf("FAIL: %s: no Metal device to composite with\n", c.name.UTF8String);
            ++g_failed;
        } else if (writePNG(px, (int)c.width, (int)c.height, c.name)) {
            printf("  wrote %s\n", c.name.UTF8String);
            ++g_written;
        } else {
            printf("FAIL: %s: could not write\n", c.name.UTF8String);
            ++g_failed;
        }
        [window close];
    }
}

// The other covers through the same pipeline, side by side, so their
// palettes and backdrops can be compared.
void renderStrip(bool dark) {
    const CGImageRef sources[] = {coverNight(1000), coverStripes(1000), coverDisc(1000), coverPortrait(600, 900)};
    for (int i = 0; i < 4; ++i) {
        Case c;
        c.name = [NSString stringWithFormat:@"cover%d-440x560-%@.png", i + 1, dark ? @"dark" : @"light"];
        c.width = 440;
        c.height = 560;
        c.dark = dark;
        @autoreleasepool {
            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, c.width, c.height)
                                                           styleMask:NSWindowStyleMaskBorderless
                                                             backing:NSBackingStoreBuffered
                                                               defer:NO];
            window.releasedWhenClosed = NO;
            window.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, c.width, c.height)];
            root.wantsLayer = YES;
            window.contentView = root;
            AlbumArtHeroView *hero = [[AlbumArtHeroView alloc] initWithFrame:root.bounds];
            [root addSubview:hero];
            const Decoded d = decode(sources[i], true);
            [hero setTitle:c.title artist:c.artist album:c.album];
            [hero setPageNames:@[ @"Front Cover" ] current:0];
            [hero showArt:d.art cover:d.cover transition:AlbumArtHeroTransitionNone];
            commitWindow(window);
            const std::vector<uint8_t> px = composited(root);
            if (!px.empty() && writePNG(px, (int)c.width, (int)c.height, c.name)) {
                printf("  wrote %s\n", c.name.UTF8String);
                ++g_written;
            } else {
                printf("FAIL: %s\n", c.name.UTF8String);
                ++g_failed;
            }
            [window close];
        }
    }
    for (CGImageRef s : sources) CGImageRelease(s);
}

}  // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

        const char *env = getenv("ALBUMART_RENDER_DIR");
        g_outDir = env && *env ? [NSString stringWithUTF8String:env]
                               : (argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"build/tests/renders");
        [[NSFileManager defaultManager] createDirectoryAtPath:g_outDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        printf("==> Hero renders in %s\n", g_outDir.UTF8String);

        for (bool dark : {true, false}) {
            NSString *look = dark ? @"dark" : @"light";
            const struct {
                CGFloat w, h;
            } sizes[] = {{220, 300}, {440, 560}, {1100, 640}};
            for (const auto &s : sizes) {
                Case c;
                c.name = [NSString stringWithFormat:@"hero-%gx%g-%@.png", s.w, s.h, look];
                c.width = s.w;
                c.height = s.h;
                c.dark = dark;
                render(c);
            }
            Case three;
            three.name = [NSString stringWithFormat:@"hero-3images-hover-440x560-%@.png", look];
            three.width = 440;
            three.height = 560;
            three.dark = dark;
            three.images = 3;
            three.hover = true;
            render(three);

            Case threeWide = three;
            threeWide.name = [NSString stringWithFormat:@"hero-3images-hover-1100x640-%@.png", look];
            threeWide.width = 1100;
            threeWide.height = 640;
            render(threeWide);

            Case noArt;
            noArt.name = [NSString stringWithFormat:@"hero-noart-440x560-%@.png", look];
            noArt.width = 440;
            noArt.height = 560;
            noArt.dark = dark;
            noArt.images = 0;
            render(noArt);

            Case noTrack = noArt;
            noTrack.name = [NSString stringWithFormat:@"hero-notrack-220x300-%@.png", look];
            noTrack.width = 220;
            noTrack.height = 300;
            noTrack.images = -1;
            render(noTrack);

            Case shellNoArt = noArt;
            shellNoArt.name = [NSString stringWithFormat:@"hero-noart-shell-440x560-%@.png", look];
            shellNoArt.shell = true;
            render(shellNoArt);

            Case portrait;
            portrait.name = [NSString stringWithFormat:@"hero-portrait-1100x640-%@.png", look];
            portrait.width = 1100;
            portrait.height = 640;
            portrait.dark = dark;
            portrait.portrait = true;
            portrait.title = @"A Much Longer Track Title That Needs Two Lines Here";
            render(portrait);

            Case row;
            row.name = [NSString stringWithFormat:@"hero-row-480x100-%@.png", look];
            row.width = 480;
            row.height = 100;
            row.dark = dark;
            render(row);

            renderStrip(dark);
        }
        printf("==> %d renders written, %d failed\n", g_written, g_failed);
    }
    return g_failed == 0 ? 0 : 1;
}
