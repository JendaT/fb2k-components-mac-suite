//
//  PVSpectrumView.mm
//  foo_jl_playvanced_mac
//

#import "PVSpectrumView.h"
#import "../Integration/PVSpectrumFeed.h"
#include "../Core/SpectrumCore.h"
#import <QuartzCore/QuartzCore.h>

namespace {
// spotifast's base alphas at 100% opacity, except the peak cap (0.55, calmer than its 0.7).
// Every alpha is scaled by the user's Opacity setting (default 65%), so the bar's text stays calm.
constexpr CGFloat kAlphaFoot = 0.28, kAlphaTop = 0.08;
constexpr CGFloat kGlowAlpha = 0.12, kPeakAlpha = 0.55, kPulseAlpha = 0.35;
constexpr CGFloat kPeakHeight = 2.0, kPeakGap = 2.0, kGap = 2.0;
constexpr CGFloat kLightStrength = 1.5;
constexpr size_t kPaletteSide = 16;
}

@implementation PVSpectrumView {
    pv::WideAnalyser _analyser;
    std::vector<pv::RGB> _colours;
    BOOL _dark;
    BOOL _paletteDirty;
    NSTimer *_timer;
    float _samples[pv::kFftSamples];
    BOOL _observing;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        self.wantsLayer = YES;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _paletteDirty = YES;
        _dark = YES;
        memset(_samples, 0, sizeof(_samples));
        self.hidden = ![PVSpectrumFeed spectrumEnabled];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(stateChanged:) name:PVSpectrumPlayingDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(enabledChanged:) name:PVSpectrumEnabledDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(opacityChanged:) name:PVSpectrumOpacityDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)acceptsFirstResponder { return NO; }

#pragma mark - State

- (BOOL)shouldRun {
    if ([PVSpectrumFeed isShutDown] || !self.window || self.isHiddenOrHasHiddenAncestor) return NO;
    if (![PVSpectrumFeed spectrumEnabled]) return NO;
    if (!(self.window.occlusionState & NSWindowOcclusionStateVisible)) return NO;
    return [PVSpectrumFeed shared].playing || !_analyser.settled();
}

- (void)updateTimer {
    BOOL run = [self shouldRun];
    if (run && !_timer) {
        __weak PVSpectrumView *weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:1.0 / 60.0 repeats:YES block:^(NSTimer *) { [weakSelf tick]; }];
        [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    } else if (!run && _timer) {
        [_timer invalidate];
        _timer = nil;
    }
}

- (void)stateChanged:(NSNotification *)note { [self updateTimer]; }

- (void)opacityChanged:(NSNotification *)note { [self setNeedsDisplay:YES]; }

- (void)enabledChanged:(NSNotification *)note {
    BOOL on = [PVSpectrumFeed spectrumEnabled];
    self.hidden = !on;
    if (!on) {
        _analyser.reset();
        [[PVSpectrumFeed shared] releaseStream];
    }
    [self updateTimer];
    [self setNeedsDisplay:YES];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:nil];
    if (self.window) {
        [nc addObserver:self selector:@selector(stateChanged:)
                   name:NSWindowDidChangeOcclusionStateNotification object:self.window];
    }
    [self updateTimer];
}

- (void)viewDidHide { [super viewDidHide]; [self updateTimer]; }
- (void)viewDidUnhide { [super viewDidUnhide]; [self updateTimer]; }

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    _paletteDirty = YES;
    [self setNeedsDisplay:YES];
}

#pragma mark - Palette

- (void)setArtworkImage:(NSImage *)artworkImage {
    _artworkImage = artworkImage;
    _paletteDirty = YES;
    [self setNeedsDisplay:YES];
}

- (pv::RGB)rgbFromColor:(NSColor *)color {
    NSColor *c = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] ?: [NSColor systemBlueColor];
    return {(float)c.redComponent, (float)c.greenComponent, (float)c.blueComponent};
}

// Cheap: downscale to 16x16 and bucket those 256 pixels.
- (std::vector<pv::RGB>)coverHuesOfImage:(NSImage *)image {
    if (!image) return {};
    CGImageRef cg = [image CGImageForProposedRect:nil context:nil hints:nil];
    if (!cg) return {};
    uint8_t rgba[kPaletteSide * kPaletteSide * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(rgba, kPaletteSide, kPaletteSide, 8, kPaletteSide * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return {};
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, kPaletteSide, kPaletteSide), cg);
    CGContextRelease(ctx);
    uint8_t rgb[kPaletteSide * kPaletteSide * 3];
    size_t n = 0;
    for (size_t i = 0; i < kPaletteSide * kPaletteSide; i++) {
        if (rgba[i * 4 + 3] < 128) continue;   // transparent corners
        float a = rgba[i * 4 + 3] / 255.0f;     // un-premultiply
        for (int c = 0; c < 3; c++) rgb[n * 3 + c] = (uint8_t)std::min(255.0f, rgba[i * 4 + c] / a);
        n++;
    }
    return pv::coverHues(rgb, n);
}

- (void)rebuildPaletteIfNeeded {
    NSAppearanceName name = [self.effectiveAppearance bestMatchFromAppearancesWithNames:
                             @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    BOOL dark = [name isEqualToString:NSAppearanceNameDarkAqua];
    if (!_paletteDirty && dark == _dark) return;
    _dark = dark;
    _paletteDirty = NO;
    __block pv::RGB accent;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        accent = [self rgbFromColor:[NSColor controlAccentColor]];
    }];
    _colours = pv::visColours([self coverHuesOfImage:_artworkImage], accent, _dark);
}

#pragma mark - Tick

- (void)tick {
    if (![self shouldRun]) { [self updateTimer]; return; }
    PVSpectrumFeed *feed = [PVSpectrumFeed shared];
    if (!(feed.playing && [feed copyWindow:_samples])) memset(_samples, 0, sizeof(_samples));
    _analyser.step(_samples, CACurrentMediaTime());
    [self setNeedsDisplay:YES];
    if (!feed.playing && _analyser.settled()) [self updateTimer];
}

#pragma mark - Drawing

static void fillGradient(CGContextRef ctx, CGColorSpaceRef space, CGRect r,
                         pv::RGB c, CGFloat topAlpha, CGFloat bottomAlpha) {
    if (r.size.width <= 0 || r.size.height <= 0) return;
    CGFloat comps[8] = {c.r, c.g, c.b, topAlpha, c.r, c.g, c.b, bottomAlpha};
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, nullptr, 2);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, r);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)), 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(g);
}

- (void)drawRect:(NSRect)dirtyRect {
    [self rebuildPaletteIfNeeded];
    if (_colours.empty() || _analyser.settled()) return;
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);

    const CGFloat opacity = [PVSpectrumFeed spectrumOpacity] / 100.0;
    const CGFloat strength = (_dark ? 1.0 : kLightStrength) * opacity;
    const NSRect rect = self.bounds;   // flipped: y grows downward, foot at maxY
    const pv::Bands &levels = _analyser.levels();
    const pv::Bands &peaks = _analyser.peaks();
    const CGFloat bands = (CGFloat)pv::kBandCount;
    const CGFloat width = (rect.size.width - kGap * (bands - 1)) / bands;
    const CGFloat reach = rect.size.height - kPeakGap - kPeakHeight - 1.0;
    if (width <= 0 || reach <= 0) { CGColorSpaceRelease(space); return; }
    const CGFloat bottom = CGRectGetMaxY(rect);

    // Bass pulse over the lower half.
    size_t bassCount = pv::kBandCount / 8;
    CGFloat bass = 0;
    for (size_t i = 0; i < bassCount; i++) bass += levels[i];
    bass /= (CGFloat)bassCount;
    pv::RGB first = pv::sweep(_colours, 0.0f);
    fillGradient(ctx, space, CGRectMake(rect.origin.x, rect.origin.y + rect.size.height / 2, rect.size.width, rect.size.height / 2),
                 first, 0.0, MIN(1.0, kPulseAlpha * strength * bass * bass));

    for (size_t i = 0; i < pv::kBandCount; i++) {
        CGFloat left = rect.origin.x + (CGFloat)i * (width + kGap);
        pv::RGB colour = pv::sweep(_colours, (float)i / (float)(pv::kBandCount - 1));
        CGFloat level = levels[i];
        CGFloat height = level * reach;
        if (height >= 1.0) {
            CGRect bar = CGRectMake(left, bottom - height, width, height);
            fillGradient(ctx, space, CGRectInset(bar, -kGap, -3.0), colour,
                         kGlowAlpha * strength * 0.3, kGlowAlpha * strength);
            CGFloat foot = kAlphaFoot * strength, top = kAlphaTop * strength;
            fillGradient(ctx, space, bar, colour, foot + (top - foot) * level, foot);
        }
        CGFloat cap = peaks[i] * reach;
        if (cap >= 2.0) {
            CGFloat y = bottom - cap - kPeakGap;
            CGFloat fc[4] = {colour.r, colour.g, colour.b, kPeakAlpha * opacity};
            CGContextSetFillColorSpace(ctx, space);
            CGContextSetFillColor(ctx, fc);
            CGContextFillRect(ctx, CGRectMake(left, y - kPeakHeight, width, kPeakHeight));
        }
    }
    CGColorSpaceRelease(space);
}

@end
