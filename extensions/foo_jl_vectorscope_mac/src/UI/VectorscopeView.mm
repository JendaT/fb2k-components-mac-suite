//
//  VectorscopeView.mm
//  foo_jl_vectorscope_mac
//

#import "VectorscopeView.h"
#include "../Core/VectorscopeConfig.h"
#include "../Core/PhosphorBuffer.h"
#include "../Core/ScopeLayout.h"
#include "../Core/StereoAnalysis.h"
#include "../../../../shared/UIStyles.h"
#include "../../../../shared/ThemeColor.h"
#include <algorithm>
#include <cmath>
#include <vector>

namespace {
    // Trace image resolution: device pixels, in steps so a live resize does
    // not reallocate (and clear) the afterglow on every mouse move.
    const NSInteger kTraceStep = 16;
    const NSInteger kTraceMinSide = 32;
    const NSInteger kTraceMaxSide = 1024;

    // Bars ease to new readings over this long.
    const double kBarEase = 0.08;
    // A held end of the recent range closes in on the bar over this long.
    const double kRangeRelease = 0.25;

    const int kMaxRows = 3;

    const CGFloat kRangeAlpha = 0.35;

    // Scopes smaller than this skip the quarter-scale guide.
    const CGFloat kMinQuarterRingRadius = 80.0;
}

// The moving part of the correlation meter: the bars and their readouts, in
// a view just large enough for them. Redrawn every frame, they would
// otherwise have the scope view's whole backing store updated with them.
@interface VectorscopeBarsView : NSView
@property (nonatomic, copy, nullable) void (^drawHandler)(void);
@end

@implementation VectorscopeBarsView
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }   // the mouse is the scope view's
- (void)drawRect:(NSRect)dirtyRect {
    if (self.drawHandler) self.drawHandler();
}
@end

@implementation VectorscopeView {
    // One afterglow layer, or one per band when the trace is coloured by band.
    PhosphorBuffer _phosphor[kPhosphorBands];
    uint32_t _lut[256];      // in _imageColorSpace
    uint32_t _bandMatched[kPhosphorBands];  // band colours in _imageColorSpace
    bool     _lutDirty;
    bool     _traceEmpty;
    CALayer *_traceLayer;
    CGColorSpaceRef _colorSpace;       // theme colours': Display P3
    CGColorSpaceRef _imageColorSpace;  // the window's, or _colorSpace without a window

    // Cached settings (refreshed via reloadSettings)
    bool     _lissajous;     // square L/R picture instead of the M/S diamond
    bool     _connect;
    bool     _bandTrace;     // trace coloured by band
    double   _dotSize;       // points; 0 = auto
    double   _persistence;   // seconds
    float    _brightness;    // energy multiplier
    bool     _showCorrelation;
    bool     _bandMode;
    int      _meterPosition; // scope_layout::MeterPosition
    int      _barThickness;  // points
    bool     _showGrid;
    bool     _showLabels;
    int      _gridOpacity;
    bool     _glass;
    int      _colorMode;     // vectorscope_config::ColorMode
    uint32_t _traceColorLight, _bgColorLight, _gridColorLight;
    uint32_t _traceColorDark,  _bgColorDark,  _gridColorDark;
    uint32_t _bandColorLight[kPhosphorBands], _bandColorDark[kPhosphorBands];

    // Layout (recomputed on resize / settings change)
    scope_layout::Result _layout;
    NSRect   _plotRect;      // square the diamond is inscribed in; empty = hidden
    NSRect   _corrRect;      // correlation meter strip; empty = hidden
    VectorscopeBarsView *_barsView;   // over that strip
    bool     _labelsVisible;

    // Correlation rows: [0] broadband, or low / mid / high in band mode.
    float    _target[kMaxRows];
    bool     _targetSilent[kMaxRows];
    float    _shown[kMaxRows];
    bool     _shownSilent[kMaxRows];
    // How far each shown reading has swung recently; off when the hold is 0.
    double   _rangeHold;     // seconds
    stereo::HeldRange _range[kMaxRows];

    // Built on first use after a settings or appearance change.
    NSDictionary *_labelAttrs;
    NSMutableDictionary<NSString *, NSValue *> *_labelSizes;   // of texts drawn with them
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        // The afterglow image is built from theme colours: Display P3.
        _colorSpace = JLCreateThemeColorSpace();
        _imageColorSpace = CGColorSpaceRetain(_colorSpace);
        _traceEmpty = true;
        for (int i = 0; i < kMaxRows; ++i) {
            _target[i] = _shown[i] = 0.0f;
            _targetSilent[i] = _shownSilent[i] = true;
        }

        _traceLayer = [CALayer layer];
        _traceLayer.contentsGravity = kCAGravityResize;
        _traceLayer.magnificationFilter = kCAFilterLinear;
        _traceLayer.minificationFilter = kCAFilterLinear;
        // The image changes every frame; implicit cross-fades would smear it.
        _traceLayer.actions = @{ @"contents": [NSNull null], @"bounds": [NSNull null],
                                 @"position": [NSNull null], @"hidden": [NSNull null] };
        [self.layer addSublayer:_traceLayer];

        _barsView = [[VectorscopeBarsView alloc] initWithFrame:NSZeroRect];
        _barsView.wantsLayer = YES;
        __weak VectorscopeView *weakSelf = self;
        _barsView.drawHandler = ^{ [weakSelf drawBars]; };
        [self addSubview:_barsView];

        [self reloadSettings];
    }
    return self;
}

- (void)dealloc {
    if (_colorSpace) CGColorSpaceRelease(_colorSpace);
    if (_imageColorSpace) CGColorSpaceRelease(_imageColorSpace);
}

- (BOOL)isFlipped { return NO; }  // origin bottom-left: y grows upward like the scope

- (void)reloadSettings {
    using namespace vectorscope_config;
    _lissajous    = getConfigInt(kKeyScopeStyle, kDefaultScopeStyle) == ScopeStyleLissajous;
    _connect      = getConfigInt(kKeyDrawMode, kDefaultDrawMode) != DrawModeDots;
    const bool bandTrace = getConfigInt(kKeyTraceColorMode, kDefaultTraceColorMode) == TraceColorBands;
    if (bandTrace != _bandTrace) {
        // The layers mean something else now; drop them (and their memory).
        for (PhosphorBuffer &layer : _phosphor) layer = PhosphorBuffer();
        _bandTrace = bandTrace;
        _traceEmpty = true;
        _traceLayer.contents = nil;
    }
    _persistence  = getConfigIntClamped(kKeyPersistenceMs, kDefaultPersistenceMs,
                                        kMinPersistenceMs, kMaxPersistenceMs) / 1000.0;
    // 0-100 slider -> 0.1x .. 4x, exponential so each step looks even.
    _brightness   = 0.1f * std::pow(40.0f, getConfigIntClamped(kKeyBrightness, kDefaultBrightness, 0, 100) / 100.0f);
    _showCorrelation = getConfigBool(kKeyShowCorrelation, kDefaultShowCorrelation);
    _bandMode     = getConfigInt(kKeyCorrelationMode, kDefaultCorrelationMode) == CorrelationBands;
    _meterPosition = (int)getConfigInt(kKeyMeterPosition, kDefaultMeterPosition);
    _rangeHold    = getConfigIntClamped(kKeyRangeHoldMs, kDefaultRangeHoldMs, 0, kMaxRangeHoldMs) / 1000.0;
    for (int i = 0; i < kMaxRows; ++i) _range[i].configure(_rangeHold, kRangeRelease);
    _barThickness = getConfigIntClamped(kKeyBarThickness, kDefaultBarThickness, kMinBarThickness, kMaxBarThickness);
    _showGrid     = getConfigBool(kKeyShowGrid, kDefaultShowGrid);
    _showLabels   = getConfigBool(kKeyShowLabels, kDefaultShowLabels);
    _gridOpacity  = getConfigIntClamped(kKeyGridOpacity, kDefaultGridOpacity, 0, 100);
    _glass        = getConfigBool(kKeyGlassBackground, kDefaultGlassBackground);
    _colorMode    = getConfigIntClamped(kKeyColorMode, kDefaultColorMode, ColorModeSystem, ColorModeDark);
    _traceColorLight = (uint32_t)getConfigInt(kKeyTraceColorLight, kDefaultTraceColorLight);
    _bgColorLight    = (uint32_t)getConfigInt(kKeyBgColorLight, kDefaultBgColorLight);
    _gridColorLight  = (uint32_t)getConfigInt(kKeyGridColorLight, kDefaultGridColorLight);
    _traceColorDark  = (uint32_t)getConfigInt(kKeyTraceColorDark, kDefaultTraceColorDark);
    _bgColorDark     = (uint32_t)getConfigInt(kKeyBgColorDark, kDefaultBgColorDark);
    _gridColorDark   = (uint32_t)getConfigInt(kKeyGridColorDark, kDefaultGridColorDark);
    // Anything under the smallest size the slider offers is auto.
    const int dotSize = getConfigIntClamped(kKeyDotSize, kDefaultDotSize, 0, kMaxDotSize);
    _dotSize      = dotSize < kMinDotSize ? 0.0 : dotSize / 10.0;
    for (int b = 0; b < kPhosphorBands; ++b) {
        _bandColorLight[b] = (uint32_t)getConfigInt(kKeyBandColorLight[b], kDefaultBandColorLight[b]);
        _bandColorDark[b]  = (uint32_t)getConfigInt(kKeyBandColorDark[b], kDefaultBandColorDark[b]);
    }
    _lutDirty = true;
    [self forgetLabels];
    [self updateLayout];
    [self setNeedsDisplay:YES];
}

#pragma mark - Layout

- (NSInteger)rowCount { return _bandMode ? 3 : 1; }

- (int)layerCount { return _bandTrace ? kPhosphorBands : 1; }

- (void)updateLayout {
    const NSRect b = self.bounds;

    scope_layout::Input in;
    in.width = b.size.width;
    in.height = b.size.height;
    in.position = _meterPosition;
    in.showMeter = _showCorrelation;
    in.bars = (int)[self rowCount];
    in.barThickness = _barThickness;
    in.labels = _showLabels;
    _layout = scope_layout::layout(in);

    _plotRect = NSMakeRect(_layout.plot.x, _layout.plot.y, _layout.plot.w, _layout.plot.h);
    _corrRect = NSMakeRect(_layout.meter.x, _layout.meter.y, _layout.meter.w, _layout.meter.h);
    _labelsVisible = _layout.axisLabels;
    // The bars view covers the strip, on whole device pixels, and draws in
    // this view's coordinates.
    const NSRect strip = NSIsEmptyRect(_corrRect)
        ? NSZeroRect : [self backingAlignedRect:_corrRect options:NSAlignAllEdgesOutward];
    _barsView.hidden = NSIsEmptyRect(strip);
    _barsView.frame = strip;
    _barsView.boundsOrigin = strip.origin;
    [_barsView setNeedsDisplay:YES];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _traceLayer.hidden = NSIsEmptyRect(_plotRect);
    _traceLayer.frame = _plotRect;
    [CATransaction commit];

    if (!NSIsEmptyRect(_plotRect)) {
        const CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
        NSInteger px = (NSInteger)std::lround(_plotRect.size.width * scale / kTraceStep) * kTraceStep;
        px = std::max(kTraceMinSide, std::min(px, kTraceMaxSide));
        if (px != _phosphor[0].side()) {
            for (int i = 0; i < [self layerCount]; ++i) _phosphor[i].resize((int)px);
            _traceEmpty = true;
            _traceLayer.contents = nil;
        }
        // Dot size is set in points; the buffer works in its own pixels.
        const double pixelsPerPoint = _phosphor[0].side() / _plotRect.size.width;
        const float dot = (float)(scope_layout::dotSize(_dotSize, _plotRect.size.width) * pixelsPerPoint);
        for (int i = 0; i < [self layerCount]; ++i) _phosphor[i].setDotSize(dot);
    }
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self updateLayout];
    [self setNeedsDisplay:YES];
}

// The trace resolution follows the screen's pixel density, its colours the
// screen's colour space.
- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self updateImageColorSpace];
    [self updateLayout];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self updateImageColorSpace];
    [self updateLayout];
    if ([self.delegate respondsToSelector:@selector(vectorscopeViewDidMoveToWindow:)]) {
        [self.delegate vectorscopeViewDidMoveToWindow:self];
    }
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if ([self.delegate respondsToSelector:@selector(vectorscopeViewDidUnhide:)]) {
        [self.delegate vectorscopeViewDidUnhide:self];
    }
}

// The trace image is built in the window's colour space. An image in any
// other space is colour-converted by Core Animation, on the main thread,
// every frame.
- (void)updateImageColorSpace {
    CGColorSpaceRef target = self.window.colorSpace.CGColorSpace ?: _colorSpace;
    if (_imageColorSpace && CFEqual(target, _imageColorSpace)) return;
    if (_imageColorSpace) CGColorSpaceRelease(_imageColorSpace);
    _imageColorSpace = CGColorSpaceRetain(target);
    _lutDirty = true;
}

// Convert `n` premultiplied RGBA pixels from the theme colour space to the
// image's, in place, the way Core Animation would have converted the image.
- (void)matchPixels:(uint32_t *)px count:(size_t)n {
    if (!_imageColorSpace || CFEqual(_imageColorSpace, _colorSpace)) return;
    const CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
    std::vector<uint32_t> out(n, 0);
    CGContextRef ctx = CGBitmapContextCreate(out.data(), n, 1, 8, n * 4, _imageColorSpace, info);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, px, n * 4, NULL);
    CGImageRef image = provider ? CGImageCreate(n, 1, 8, 32, n * 4, _colorSpace, info,
                                                provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    if (ctx && image) {
        CGContextSetBlendMode(ctx, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
        CGContextDrawImage(ctx, CGRectMake(0, 0, n, 1), image);
        std::copy(out.begin(), out.end(), px);
    }
    if (image) CGImageRelease(image);
    if (provider) CGDataProviderRelease(provider);
    if (ctx) CGContextRelease(ctx);
}

// Band colours (ARGB, not premultiplied) in the image's colour space. Bands
// mix per pixel, so their colours are matched rather than the result.
- (void)matchBandColours:(const uint32_t *)argb {
    uint8_t rgba[kPhosphorBands][4];
    for (int b = 0; b < kPhosphorBands; ++b) {
        rgba[b][0] = (argb[b] >> 16) & 0xFF;
        rgba[b][1] = (argb[b] >> 8) & 0xFF;
        rgba[b][2] = argb[b] & 0xFF;
        rgba[b][3] = 0xFF;
    }
    [self matchPixels:(uint32_t *)rgba count:kPhosphorBands];
    for (int b = 0; b < kPhosphorBands; ++b) {
        _bandMatched[b] = (argb[b] & 0xFF000000u) | ((uint32_t)rgba[b][0] << 16) |
                          ((uint32_t)rgba[b][1] << 8) | rgba[b][2];
    }
}

#pragma mark - Color helpers

// Theme colours are Display P3 (shared/ThemeColor.h).
static NSColor *colorFromARGB(uint32_t argb) {
    return JLColorFromARGB(argb);
}

// Light mode or Dark mode keeps that colour pair; System follows
// foobar2000's appearance. The controller pins the panel's appearance to
// match, so system colours drawn here agree with the pair.
- (BOOL)usesDarkColours {
    switch (_colorMode) {
        case vectorscope_config::ColorModeLight: return NO;
        case vectorscope_config::ColorModeDark:  return YES;
        default:                                 return fb2k_ui::isDarkMode();
    }
}

- (uint32_t)traceARGB {
    return [self usesDarkColours] ? _traceColorDark : _traceColorLight;
}

- (const uint32_t *)bandARGB {
    return [self usesDarkColours] ? _bandColorDark : _bandColorLight;
}

- (NSColor *)traceColor { return colorFromARGB([self traceARGB]); }

- (NSColor *)bgColor {
    return colorFromARGB([self usesDarkColours] ? _bgColorDark : _bgColorLight);
}

- (NSColor *)gridColor {
    return colorFromARGB([self usesDarkColours] ? _gridColorDark : _gridColorLight);
}

- (NSColor *)gridLineColor {
    return [[self gridColor] colorWithAlphaComponent:_gridOpacity / 100.0];
}

- (NSColor *)gridLabelColor {
    // Labels track opacity directly so 0% hides the grid entirely. A gentle
    // boost keeps them a touch more legible than the lines at low settings.
    CGFloat a = _gridOpacity / 100.0;
    if (a > 0.0) a = MIN(1.0, a * 1.4);
    return [[self gridColor] colorWithAlphaComponent:a];
}

- (NSDictionary *)labelAttrs {
    if (!_labelAttrs) {
        _labelAttrs = @{
            NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: [self gridLabelColor]
        };
    }
    return _labelAttrs;
}

// Size of a text in the label font; the readouts are measured every frame.
- (NSSize)labelSize:(NSString *)text {
    NSValue *known = _labelSizes[text];
    if (known) return known.sizeValue;
    const NSSize size = [text sizeWithAttributes:[self labelAttrs]];
    if (!_labelSizes) _labelSizes = [NSMutableDictionary dictionary];
    _labelSizes[text] = [NSValue valueWithSize:size];
    return size;
}

- (void)forgetLabels {
    _labelAttrs = nil;
    _labelSizes = nil;
}

#pragma mark - Trace

- (BOOL)advanceTrace:(const float *)xy
               bands:(const float * const *)bands
               count:(NSInteger)count
          sampleRate:(double)sampleRate
           deltaTime:(double)dt {
    [self easeBars:dt];

    if (NSIsEmptyRect(_plotRect) || _phosphor[0].side() < kTraceMinSide) return NO;
    const int layers = [self layerCount];
    const float *points[kPhosphorBands] = { xy, NULL, NULL };
    if (_bandTrace) {
        for (int i = 0; i < layers; ++i) points[i] = bands ? bands[i] : NULL;
    }
    for (int i = 0; i < layers; ++i) if (!points[i]) count = 0;
    if (sampleRate <= 0) count = 0;
    if (count <= 0 && _traceEmpty) return NO;

    const float keep = (float)std::exp(-std::max(dt, 0.0) / _persistence);
    // Energy per sample, normalised so brightness does not depend on the
    // sample rate or the afterglow time, and only mildly on panel size.
    const double side = _phosphor[0].side();
    const float energy = count > 0
        ? (float)(_brightness * 2.0 * side * std::sqrt(side) / (sampleRate * _persistence)) : 0.0f;
    float remaining = 0.0f;
    for (int i = 0; i < layers; ++i) {
        remaining = std::max(remaining, _phosphor[i].decay(keep));
        if (count > 0) _phosphor[i].addTrace(points[i], (size_t)count, energy, _connect);
        else _phosphor[i].breakTrace();
    }
    _traceEmpty = (count <= 0 && remaining <= 0.0f);

    [self presentTrace];
    return !_traceEmpty;
}

- (void)presentTrace {
    if (_traceEmpty) {
        _traceLayer.contents = nil;
        return;
    }
    // The white-hot core only reads as "brighter" on a dark background.
    const bool hotCore = [self usesDarkColours];
    if (_lutDirty) {
        buildPhosphorLUT([self traceARGB], hotCore, _lut);
        [self matchPixels:_lut count:256];
        [self matchBandColours:[self bandARGB]];
        _lutDirty = false;
    }

    const size_t side = (size_t)_phosphor[0].side();
    NSMutableData *pixels = [NSMutableData dataWithLength:side * side * 4];
    if (!pixels) return;
    if (_bandTrace) {
        renderPhosphorBands(_phosphor, _bandMatched, hotCore, (uint8_t *)pixels.mutableBytes);
    } else {
        _phosphor[0].render((uint8_t *)pixels.mutableBytes, _lut);
    }

    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(side, side, 8, 32, side * 4, _imageColorSpace,
                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                                     provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (!image) return;
    _traceLayer.contents = (__bridge id)image;
    CGImageRelease(image);
}

- (void)clearTrace {
    for (PhosphorBuffer &layer : _phosphor) layer.clear();
    _traceEmpty = true;
    _traceLayer.contents = nil;
    for (int i = 0; i < kMaxRows; ++i) {
        _target[i] = _shown[i] = 0.0f;
        _targetSilent[i] = _shownSilent[i] = true;
        _range[i].reset(0.0f);
    }
    [_barsView setNeedsDisplay:YES];
}

#pragma mark - Correlation

- (void)setCorrelation:(float)wide
                silent:(BOOL)wideSilent
                 bands:(const float *)bands
           bandsSilent:(const BOOL *)bandsSilent {
    for (int i = 0; i < kMaxRows; ++i) {
        const bool silent = _bandMode ? bandsSilent[i] : (i == 0 ? wideSilent : true);
        const float v = _bandMode ? bands[i] : (i == 0 ? wide : 0.0f);
        _targetSilent[i] = silent;
        _target[i] = silent ? 0.0f : std::max(-1.0f, std::min(1.0f, v));
    }
}

- (void)easeBars:(double)dt {
    const float k = (float)(1.0 - std::exp(-std::max(dt, 0.0) / kBarEase));
    bool changed = false;
    for (int i = 0; i < kMaxRows; ++i) {
        float next = _shown[i] + (_target[i] - _shown[i]) * k;
        if (std::fabs(_target[i] - next) < 0.002f) next = _target[i];
        // A silent row keeps its bar until it has eased back to the centre.
        const bool silent = _targetSilent[i] && next == 0.0f;
        if (next != _shown[i] || silent != _shownSilent[i]) changed = true;
        _shown[i] = next;
        _shownSilent[i] = silent;

        // The range starts afresh when a row comes back from silence.
        const float low = _range[i].low(), high = _range[i].high();
        if (silent) _range[i].reset(0.0f);
        else _range[i].update(next, dt);
        if (_range[i].low() != low || _range[i].high() != high) changed = true;
    }
    if (changed && !NSIsEmptyRect(_corrRect)) [_barsView setNeedsDisplay:YES];
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    if (!_glass) {
        CGContextSetFillColorWithColor(ctx, [self bgColor].CGColor);
        CGContextFillRect(ctx, self.bounds);
    }

    if (!NSIsEmptyRect(_plotRect) && NSIntersectsRect(dirtyRect, NSInsetRect(_plotRect, -scope_layout::kLabelInset, -scope_layout::kLabelInset))) {
        if (_showGrid) [self drawGridInContext:ctx];
        if (_labelsVisible) [self drawAxisLabels];
    }
    if (!NSIsEmptyRect(_corrRect) && NSIntersectsRect(dirtyRect, _corrRect)) {
        [self drawBarScaleInContext:ctx];
    }
}

// Goniometer: the diamond is full scale at gain 1, the vertical axis mid
// (L+R), the horizontal side (L-R), the diagonals left-only and right-only.
// Lissajous is the same picture turned 45 degrees: a square with left along
// x, right along y, and mid and side on the diagonals.
- (void)drawGridInContext:(CGContextRef)ctx {
    const CGFloat cx = NSMidX(_plotRect), cy = NSMidY(_plotRect);
    const CGFloat r = _plotRect.size.width / 2.0;
    const bool square = _lissajous;

    // The full-scale outline shrunk to `scale`.
    auto addOutline = [&](CGFloat scale) {
        const CGFloat s = std::round(r * scale);
        if (square) {
            // Half a pixel in, so the one-pixel stroke stays sharp.
            CGContextAddRect(ctx, CGRectMake(cx - s + 0.5, cy - s + 0.5, 2.0 * s - 1.0, 2.0 * s - 1.0));
        } else {
            CGContextMoveToPoint(ctx, cx, cy + s);
            CGContextAddLineToPoint(ctx, cx + s, cy);
            CGContextAddLineToPoint(ctx, cx, cy - s);
            CGContextAddLineToPoint(ctx, cx - s, cy);
            CGContextClosePath(ctx);
        }
    };

    CGContextSetLineWidth(ctx, 1.0);
    CGContextSetStrokeColorWithColor(ctx, [self gridLineColor].CGColor);

    CGContextBeginPath(ctx);
    addOutline(1.0);
    // Upright axes
    CGContextMoveToPoint(ctx, cx + 0.5, cy - r);
    CGContextAddLineToPoint(ctx, cx + 0.5, cy + r);
    CGContextMoveToPoint(ctx, cx - r, cy + 0.5);
    CGContextAddLineToPoint(ctx, cx + r, cy + 0.5);
    // Diagonal axes, out to the outline
    const CGFloat d = square ? r : r / 2;
    CGContextMoveToPoint(ctx, cx - d, cy + d);
    CGContextAddLineToPoint(ctx, cx + d, cy - d);
    CGContextMoveToPoint(ctx, cx + d, cy + d);
    CGContextAddLineToPoint(ctx, cx - d, cy - d);
    CGContextStrokePath(ctx);

    // Half scale (-6 dB) and, where there is room, quarter scale (-12 dB), dashed
    const CGFloat dash[] = { 2.0, 3.0 };
    CGContextSaveGState(ctx);
    CGContextSetLineDash(ctx, 0, dash, 2);
    CGContextBeginPath(ctx);
    addOutline(0.5);
    if (r >= kMinQuarterRingRadius) addOutline(0.25);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawAxisLabels {
    NSDictionary *attrs = [self labelAttrs];
    const CGFloat cx = NSMidX(_plotRect), cy = NSMidY(_plotRect);
    const CGFloat r = _plotRect.size.width / 2.0;

    auto drawCentered = [&](NSString *s, CGFloat x, CGFloat y) {
        const NSSize sz = [s sizeWithAttributes:attrs];
        [s drawAtPoint:NSMakePoint(x - sz.width / 2, y - sz.height / 2) withAttributes:attrs];
    };
    const CGFloat off = scope_layout::kLabelInset / 2.0;
    if (_lissajous) {
        // Just outside the square, at the positive end of each axis: L on
        // the right, R on top, M and S off the upper corners.
        drawCentered(@"L", cx + r + off, cy);
        drawCentered(@"R", cx, cy + r + off);
        drawCentered(@"M", cx + r + off, cy + r + off);
        drawCentered(@"S", cx - r - off, cy + r + off);
    } else {
        // Just outside the diamond: M above the top corner, S beside the side
        // corners, L / R off the middle of the upper edges.
        drawCentered(@"M", cx, cy + r + off);
        drawCentered(@"S", cx - r - off, cy);
        drawCentered(@"S", cx + r + off, cy);
        drawCentered(@"L", cx - r / 2 - off, cy + r / 2 + off);
        drawCentered(@"R", cx + r / 2 + off, cy + r / 2 + off);
    }
}

// The still part of the correlation meter, under the bars: their tracks and
// names, and the scale.
- (void)drawBarScaleInContext:(CGContextRef)ctx {
    using namespace scope_layout;
    const int rows = _layout.bars;
    if (rows == 0) return;
    const bool vertical = _layout.vertical;
    NSDictionary *attrs = [self labelAttrs];
    static NSString * const kBandNames[3] = { @"Lo", @"Mid", @"Hi" };

    NSColor *track = [[self gridColor] colorWithAlphaComponent:0.30];
    for (int i = 0; i < rows; ++i) {
        const scope_layout::Rect &t = _layout.track[i];
        CGContextSetFillColorWithColor(ctx, track.CGColor);
        CGContextFillRect(ctx, CGRectMake(t.x, t.y, t.w, t.h));
        if (!_showLabels || !_bandMode) continue;
        const NSSize sz = [self labelSize:kBandNames[i]];
        const scope_layout::Rect &line = _layout.legend[i];
        const NSPoint at = vertical ? NSMakePoint(line.x, line.y + line.h / 2.0 - sz.height / 2)
                                    : NSMakePoint(t.x - kRowLabelWidth, t.y + t.h / 2.0 - sz.height / 2);
        [kBandNames[i] drawAtPoint:at withAttributes:attrs];
    }

    if (_showLabels) {
        NSString *lo = @"-1", *zero = @"0", *hi = @"+1";
        const NSSize ls = [self labelSize:lo];
        const NSSize zs = [self labelSize:zero];
        const NSSize hs = [self labelSize:hi];
        const scope_layout::Rect &t = _layout.track[rows - 1];
        if (vertical) {
            // Right-aligned in a column on the outer edge of the strip.
            const CGFloat right = _layout.position == MeterLeft
                ? NSMinX(_corrRect) + kMeterPad + kScaleWidth - 4.0
                : NSMaxX(_corrRect) - kMeterPad;
            [hi drawAtPoint:NSMakePoint(right - hs.width, t.y + t.h - hs.height) withAttributes:attrs];
            [zero drawAtPoint:NSMakePoint(right - zs.width, std::round(t.y + t.h / 2.0) - zs.height / 2) withAttributes:attrs];
            [lo drawAtPoint:NSMakePoint(right - ls.width, t.y) withAttributes:attrs];
        } else {
            const CGFloat y = t.y - kBarGap / 2.0 - kScaleHeight + 1.0;
            [lo drawAtPoint:NSMakePoint(t.x, y) withAttributes:attrs];
            [zero drawAtPoint:NSMakePoint(std::round(t.x + t.w / 2.0) - zs.width / 2, y) withAttributes:attrs];
            [hi drawAtPoint:NSMakePoint(t.x + t.w - hs.width, y) withAttributes:attrs];
        }
    }
}

// The moving part, drawn by the bars view in this view's coordinates: the
// bars and their readouts.
- (void)drawBars {
    using namespace scope_layout;
    CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
    const int rows = _layout.bars;
    const bool vertical = _layout.vertical;
    NSDictionary *attrs = [self labelAttrs];

    // Band bars take the band colours of a band-coloured trace, so the meter
    // doubles as its legend.
    const bool bandColors = _bandTrace && _bandMode;
    NSColor *positive = [self traceColor];
    NSColor *negative = [NSColor systemRedColor];
    NSColor *tick = [[self gridColor] colorWithAlphaComponent:0.9];

    for (int i = 0; i < rows; ++i) {
        const scope_layout::Rect &t = _layout.track[i];
        // Along the bar -1 is at `lo` and +1 at `hi`; `across` is its other axis.
        const CGFloat lo = vertical ? t.y : t.x;
        const CGFloat hi = lo + (vertical ? t.h : t.w);
        const CGFloat mid = std::round((lo + hi) / 2.0);
        const CGFloat half = (hi - lo) / 2.0;
        const CGFloat across = vertical ? t.x : t.y;
        const CGFloat thickness = vertical ? t.w : t.h;
        // Slice of the bar starting at `from`, widened by `grow` on both sides.
        auto slice = [&](CGFloat from, CGFloat length, CGFloat grow) {
            return vertical ? CGRectMake(across - grow, from, thickness + 2.0 * grow, length)
                            : CGRectMake(from, across - grow, length, thickness + 2.0 * grow);
        };

        const float v = _shown[i];
        if (!_shownSilent[i]) {
            const CGFloat p = mid + v * half;
            if (bandColors) positive = colorFromARGB([self bandARGB][i]);
            if (_rangeHold > 0.0) {
                // Recent range, dim behind the bar: where the reading has just been.
                const CGFloat from = mid + _range[i].low() * half;
                const CGFloat to = mid + _range[i].high() * half;
                if (from < mid) {
                    CGContextSetFillColorWithColor(ctx, [negative colorWithAlphaComponent:kRangeAlpha].CGColor);
                    CGContextFillRect(ctx, slice(from, std::min(to, mid) - from, 0.0));
                }
                if (to > mid) {
                    CGContextSetFillColorWithColor(ctx, [positive colorWithAlphaComponent:kRangeAlpha].CGColor);
                    CGContextFillRect(ctx, slice(std::max(from, mid), to - std::max(from, mid), 0.0));
                }
            }
            CGContextSetFillColorWithColor(ctx, (v >= 0 ? positive : negative).CGColor);
            CGContextFillRect(ctx, slice(std::min(mid, p), std::fabs(p - mid), 0.0));
            // Cursor stays visible when the reading sits at the centre.
            CGContextFillRect(ctx, slice(std::max(lo, std::min(hi - 2.0, p - 1.0)), 2.0, 1.0));
        }
        CGContextSetFillColorWithColor(ctx, tick.CGColor);
        CGContextFillRect(ctx, slice(mid - 0.5, 1.0, 1.0));

        if (_showLabels) {
            NSString *readout = _shownSilent[i] ? @"--" : [NSString stringWithFormat:@"%+.2f", v];
            const NSSize sz = [self labelSize:readout];
            NSPoint at;
            if (vertical) {
                const scope_layout::Rect &line = _layout.legend[i];
                const CGFloat x = _bandMode ? line.x + line.w - sz.width : line.x + line.w / 2.0 - sz.width / 2;
                at = NSMakePoint(x, line.y + line.h / 2.0 - sz.height / 2);
            } else {
                at = NSMakePoint(t.x + t.w + kReadoutWidth - sz.width, t.y + t.h / 2.0 - sz.height / 2);
            }
            [readout drawAtPoint:at withAttributes:attrs];
        }
    }
}

#pragma mark - Appearance changes

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    _lutDirty = true;
    [self forgetLabels];
    [self setNeedsDisplay:YES];
    [_barsView setNeedsDisplay:YES];
}

#pragma mark - Mouse

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];  // ctrl-click opens the context menu
        return;
    }
    [super mouseDown:event];
}

#pragma mark - Context menu

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self.delegate respondsToSelector:@selector(vectorscopeViewRequestsContextMenu:atPoint:)]) {
        [self.delegate vectorscopeViewRequestsContextMenu:self atPoint:pt];
    } else {
        [super rightMouseDown:event];
    }
}

@end
