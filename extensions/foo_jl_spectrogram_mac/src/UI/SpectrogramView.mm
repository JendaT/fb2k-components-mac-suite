//
//  SpectrogramView.mm
//  foo_jl_spectrogram_mac
//

#import "SpectrogramView.h"
#include "../Integration/SpectrogramServices.h"
#include "../../../../shared/UIStyles.h"
#include "../../../../shared/ThemeColor.h"
#import "Bridge.h"
#include "MacCanvas.h"
#include "Services.h"
#include "spectrogram/SpectrogramPanel.h"
#include <deque>

using jl::spectrogram::ColumnStrip;
using jl::spectrogram::SpectrogramPanel;
using jl::spectrogram::colormap::kLutSize;

namespace {
    // The image of a tile of the strip, by the tile's id.
    struct TileLayer {
        uint64_t id;
        CALayer *layer;
    };

    // Made with the view's memory: AppKit may ask for a layout before init is done.
    struct Panel : SpectrogramPanel {
        Panel() : SpectrogramPanel(jl::makeTextMeasurer()) {}
    };

    void releasePixels(void *info, const void *data, size_t size) {
        free((void *)data);
    }
}

// Layer-hosting view holding the tile layers.
@interface SpectrogramPlotView : NSView
@end

@implementation SpectrogramPlotView
- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        CALayer *root = [CALayer layer];
        root.masksToBounds = YES;
        // Adding or removing a sublayer would otherwise cross-fade the whole
        // picture for a quarter second each time a tile starts.
        root.actions = @{ @"sublayers": [NSNull null] };
        self.layer = root;
        self.wantsLayer = YES;
        // Views stopped clipping by default with the macOS 14 SDK, and the
        // view's setting overrides the layer's: older tiles would draw over
        // the labels beside or below the plot.
        if (@available(macOS 14.0, *)) self.clipsToBounds = YES;
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

// Transparent view above the plot for the axis, gridlines, legend, and readout.
@interface SpectrogramOverlayView : NSView
@property (nonatomic, copy, nullable) void (^drawHandler)(void);
@end

@implementation SpectrogramOverlayView
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    if (self.drawHandler) self.drawHandler();
}
@end

@implementation SpectrogramView {
    SpectrogramPlotView *_plotView;
    SpectrogramOverlayView *_overlayView;

    Panel _panel;
    std::deque<TileLayer> _layers;  // oldest first, for the strip's tiles from the oldest on
    uint32_t _tileLut[kLutSize];    // the panel's, matched to _tileColorSpace
    CGColorSpaceRef _tileColorSpace; // the window's, or the panel's without a window
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;

        _plotView = [[SpectrogramPlotView alloc] initWithFrame:self.bounds];
        [self addSubview:_plotView];

        _overlayView = [[SpectrogramOverlayView alloc] initWithFrame:self.bounds];
        __weak typeof(self) weakSelf = self;
        _overlayView.drawHandler = ^{ [weakSelf drawOverlay]; };
        [self addSubview:_overlayView];

        [self reloadSettings];
    }
    return self;
}

- (void)dealloc {
    if (_tileColorSpace) CGColorSpaceRelease(_tileColorSpace);
}

- (BOOL)isFlipped { return NO; }  // origin bottom-left: frequency grows upward / rightward

- (BOOL)fullScreen { return _panel.fullScreen; }
- (void)setFullScreen:(BOOL)fullScreen {
    if (_panel.fullScreen == (bool)fullScreen) return;
    _panel.fullScreen = fullScreen;
    [self reloadSettings];
}

- (BOOL)hostTransparent { return _panel.transparent; }
- (void)setHostTransparent:(BOOL)transparent { _panel.transparent = transparent; }
- (BOOL)ignoresColourMode { return _panel.ignoresColourMode; }
- (void)setIgnoresColourMode:(BOOL)ignores { _panel.ignoresColourMode = ignores; }

- (void)reloadSettings {
    _panel.reload(spectrogramSettings());

    const std::optional<bool> dark = _panel.pinnedToDark();
    NSAppearanceName appearance = !dark ? nil : *dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    if (!(appearance ? [self.appearance.name isEqualToString:appearance] : !self.appearance)) {
        self.appearance = appearance ? [NSAppearance appearanceNamed:appearance] : nil;
    }

    [self rebuildTileLut];
    _plotView.layer.backgroundColor = jl::colour({_panel.floor()}, nil).CGColor;
    [self setNeedsDisplay:YES];

    [self layoutPlot];
}

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    const std::optional<jl::Colour> background = _panel.background(fb2k_ui::isDarkMode());
    self.layer.backgroundColor = background ? jl::colour({*background}, nil).CGColor : nil;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
    [_overlayView setNeedsDisplay:YES];
}

// Tiles are filled from the LUT matched once to the window's colour space and
// tagged with it. A tile in any other space is colour-converted by Core
// Animation, on the main thread, every time it is uploaded.
- (void)rebuildTileLut {
    const uint32_t *lut = _panel.lut();
    CGColorSpaceRef own = _panel.lutSpace() == jl::ColourSpace::DisplayP3 ? JLCreateThemeColorSpace()
                                                                           : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    std::copy(lut, lut + kLutSize, _tileLut);
    if (_tileColorSpace) CGColorSpaceRelease(_tileColorSpace);
    _tileColorSpace = own;

    CGColorSpaceRef target = self.window.colorSpace.CGColorSpace;
    if (!target || CFEqual(target, own)) return;

    // Draw the LUT as a one-row image into a bitmap in the window's space:
    // the same conversion Core Animation would apply to every tile.
    const CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little;
    uint32_t matched[kLutSize];
    CGContextRef ctx = CGBitmapContextCreate(matched, kLutSize, 1, 8, kLutSize * sizeof(uint32_t), target, info);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, lut, kLutSize * sizeof(uint32_t), NULL);
    CGImageRef image = provider ? CGImageCreate(kLutSize, 1, 8, 32, kLutSize * sizeof(uint32_t), own, info,
                                                provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    if (ctx && image) {
        CGContextSetBlendMode(ctx, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
        CGContextDrawImage(ctx, CGRectMake(0, 0, kLutSize, 1), image);
        for (int i = 0; i < kLutSize; ++i) _tileLut[i] = matched[i] | 0xFF000000u;
        CGColorSpaceRelease(_tileColorSpace);
        _tileColorSpace = CGColorSpaceRetain(target);
    }
    if (image) CGImageRelease(image);
    if (provider) CGDataProviderRelease(provider);
    if (ctx) CGContextRelease(ctx);
}

#pragma mark - Layout

- (void)layoutPlot {
    const NSRect b = self.bounds;
    _panel.layout(jl::size(b.size), [self columnsPerPoint], CACurrentMediaTime());
    _plotView.frame = jl::cg(_panel.layout().plot);
    _overlayView.frame = b;
    [self positionTiles];
    [_overlayView setNeedsDisplay:YES];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self layoutPlot];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self rebuildTileLut];
    [self layoutPlot];
    if ([self.delegate respondsToSelector:@selector(spectrogramViewDidMoveToWindow:)]) {
        [self.delegate spectrogramViewDidMoveToWindow:self];
    }
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if ([self.delegate respondsToSelector:@selector(spectrogramViewDidUnhide:)]) {
        [self.delegate spectrogramViewDidUnhide:self];
    }
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    // Tiles hold device pixels; another scale factor means another density.
    // Another screen may also have another colour space.
    [self clear];
    [self rebuildTileLut];
    [self layoutPlot];
}

- (NSInteger)plotRows { return _panel.rows(CACurrentMediaTime()); }

- (CGFloat)columnsPerPoint {
    const CGFloat scale = [self convertSizeToBacking:NSMakeSize(1.0, 1.0)].width;
    return scale > 0.0 ? scale : 1.0;
}

#pragma mark - Tiles

- (void)appendColumn:(const float *)levels rows:(NSInteger)rows {
    _panel.strip().append(levels, (int)rows, _tileLut);
}

- (void)addLayerForTile:(const ColumnStrip::Tile &)tile {
    CALayer *layer = [CALayer layer];
    layer.anchorPoint = CGPointZero;
    layer.opaque = YES;
    layer.contentsGravity = kCAGravityResize;
    layer.actions = @{ @"position": [NSNull null], @"bounds": [NSNull null],
                       @"contents": [NSNull null], @"onOrderIn": [NSNull null],
                       @"onOrderOut": [NSNull null] };
    [_plotView.layer addSublayer:layer];
    _layers.push_back({tile.id, layer});
}

// Tiles leave the strip at its old end only.
- (void)removeLayersOfGoneTiles {
    const auto &tiles = _panel.strip().tiles();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    while (!_layers.empty() && (tiles.empty() || _layers.front().id < tiles.front().id)) {
        [_layers.front().layer removeFromSuperlayer];
        _layers.pop_front();
    }
    [CATransaction commit];
}

// Hand the tile's filled columns to its layer as an image.
- (void)uploadTile:(const ColumnStrip::Tile &)tile to:(CALayer *)layer {
    const ColumnStrip &strip = _panel.strip();
    const size_t w = (size_t)strip.imageWidth(tile), h = (size_t)strip.imageHeight(tile);
    const size_t bytes = w * h * sizeof(uint32_t);
    uint32_t *image = (uint32_t *)malloc(bytes);
    if (!image) return;
    strip.writeImage(tile, image);

    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, image, bytes, releasePixels);
    CGImageRef cgImage = CGImageCreate(w, h, 8, 32, w * sizeof(uint32_t), _tileColorSpace,
                                       (CGBitmapInfo)kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
                                       provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    layer.contents = (__bridge id)cgImage;
    CGImageRelease(cgImage);
}

- (void)flushWithPhase:(CGFloat)phase {
    ColumnStrip &strip = _panel.strip();
    strip.setPhase(phase);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _panel.dropPassed([self columnsPerPoint]);
    [self removeLayersOfGoneTiles];
    const auto &tiles = strip.tiles();
    for (size_t i = 0; i < tiles.size(); ++i) {
        if (i == _layers.size()) [self addLayerForTile:tiles[i]];
        if (tiles[i].changed) [self uploadTile:tiles[i] to:_layers[i].layer];
    }
    strip.uploaded();
    [self positionTiles];
    [CATransaction commit];
}

- (void)positionTiles {
    [self removeLayersOfGoneTiles];
    const CGFloat scale = [self columnsPerPoint];
    const auto &tiles = _panel.strip().tiles();
    for (size_t i = 0; i < _layers.size(); ++i) _layers[i].layer.frame = jl::cg(_panel.place(tiles[i], scale));
}

- (void)clear {
    _panel.strip().clear();
    [self removeLayersOfGoneTiles];
}

#pragma mark - Overlay drawing

- (void)drawOverlay {
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    // Round corners as NSBezierPath draws them; CoreGraphics' own are a trace finer.
    CGContextSetFlatness(ctx, NSBezierPath.defaultFlatness);
    {
        jl::MacCanvas canvas(ctx, jl::MacCanvas::Y::Up);
        _panel.draw(canvas, fb2k_ui::isDarkMode());
    }
    CGContextRestoreGState(ctx);
}

#pragma mark - Mouse

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)event {
    switch (_panel.press(jl::pointer(event, self))) {
        case SpectrogramPanel::Pressed::Menu:
            [self rightMouseDown:event];  // ctrl-click
            return;
        case SpectrogramPanel::Pressed::FullScreen:
            [_overlayView setNeedsDisplay:YES];
            if ([self.delegate respondsToSelector:@selector(spectrogramViewRequestsFullScreenToggle:)]) {
                [self.delegate spectrogramViewRequestsFullScreenToggle:self];
            }
            return;
        case SpectrogramPanel::Pressed::Readout:
            [_overlayView setNeedsDisplay:YES];
            return;
    }
}

- (void)mouseDragged:(NSEvent *)event {
    if (_panel.drag(jl::pointer(event, self).at)) [_overlayView setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event {
    if (_panel.release()) [_overlayView setNeedsDisplay:YES];
}

#pragma mark - Context menu

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self.delegate respondsToSelector:@selector(spectrogramViewRequestsContextMenu:atPoint:)]) {
        [self.delegate spectrogramViewRequestsContextMenu:self atPoint:pt];
    } else {
        [super rightMouseDown:event];
    }
}

@end
