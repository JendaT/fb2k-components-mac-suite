//
//  VectorscopeView.mm
//  foo_jl_vectorscope_mac
//

#import "VectorscopeView.h"
#import "VectorscopeBarsView.h"
#include "vectorscope/ScopePicture.h"
#include "../../../../shared/UIStyles.h"
#include "../../../../shared/ThemeColor.h"
#include "Bridge.h"
#include "MacCanvas.h"
#include "Services.h"
#include <algorithm>
#include <vector>

using namespace jl::vectorscope;

// Convert premultiplied RGBA pixels between colour spaces, in place, the way
// Core Animation would have converted an image of them.
static void matchPixels(std::span<uint32_t> px, CGColorSpaceRef from, CGColorSpaceRef to) {
    if (CFEqual(to, from)) return;
    const size_t n = px.size();
    const CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaPremultipliedLast;
    std::vector<uint32_t> out(n, 0);
    CGContextRef ctx = CGBitmapContextCreate(out.data(), n, 1, 8, n * 4, to, info);
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, px.data(), n * 4, NULL);
    CGImageRef image = provider ? CGImageCreate(n, 1, 8, 32, n * 4, from, info,
                                                provider, NULL, false, kCGRenderingIntentDefault) : NULL;
    if (ctx && image) {
        CGContextSetBlendMode(ctx, kCGBlendModeCopy);
        CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
        CGContextDrawImage(ctx, CGRectMake(0, 0, n, 1), image);
        std::copy(out.begin(), out.end(), px.begin());
    }
    if (image) CGImageRelease(image);
    if (provider) CGDataProviderRelease(provider);
    if (ctx) CGContextRelease(ctx);
}

@implementation VectorscopeView {
    std::shared_ptr<ScopeEngine> _engine;
    std::unique_ptr<ScopePicture> _picture;
    CALayer *_traceLayer;
    VectorscopeBarsView *_barsView;    // over the meter's strip
    CGColorSpaceRef _colorSpace;       // theme colours': Display P3
    CGColorSpaceRef _imageColorSpace;  // the window's, or _colorSpace without a window
}

- (instancetype)initWithFrame:(NSRect)frame engine:(std::shared_ptr<ScopeEngine>)engine {
    self = [super initWithFrame:frame];
    if (self) {
        _engine = std::move(engine);
        _picture = std::make_unique<ScopePicture>(jl::makeTextMeasurer());
        self.wantsLayer = YES;
        // The afterglow image is built from theme colours: Display P3.
        _colorSpace = JLCreateThemeColorSpace();
        _imageColorSpace = CGColorSpaceRetain(_colorSpace);

        _traceLayer = [CALayer layer];
        _traceLayer.contentsGravity = kCAGravityResize;
        _traceLayer.magnificationFilter = kCAFilterLinear;
        _traceLayer.minificationFilter = kCAFilterLinear;
        // The image changes every frame; implicit cross-fades would smear it.
        _traceLayer.actions = @{ @"contents": [NSNull null], @"bounds": [NSNull null],
                                 @"position": [NSNull null], @"hidden": [NSNull null] };
        [self.layer addSublayer:_traceLayer];

        _barsView = [[VectorscopeBarsView alloc] initWithFrame:NSZeroRect];
        __weak VectorscopeView *weakSelf = self;
        _barsView.drawHandler = ^{ [weakSelf drawBars]; };
        [self addSubview:_barsView];

        [self settingsChanged];
    }
    return self;
}

- (void)dealloc {
    if (_colorSpace) CGColorSpaceRelease(_colorSpace);
    if (_imageColorSpace) CGColorSpaceRelease(_imageColorSpace);
}

- (BOOL)isFlipped { return NO; }  // origin bottom-left: y grows upward like the scope

- (void)settingsChanged {
    [self updateLayout];
    [self redrawAll];
}

- (void)redrawAll {
    [self setNeedsDisplay:YES];
    [_barsView setNeedsDisplay:YES];
}

- (void)show:(ScopeEngine::Changed)changed {
    if (changed.meter) [_barsView setNeedsDisplay:YES];
    if (changed.trace) [self presentTrace];
}

#pragma mark - Layout

- (void)updateLayout {
    _engine->resize(jl::size(self.bounds.size), self.window ? self.window.backingScaleFactor : 2.0);
    const jl::Rect plot = _engine->layout().plot;
    // On whole pixels, and drawn into in this view's coordinates.
    const jl::Rect meter = _engine->layout().meter;
    const NSRect strip = meter.empty() ? NSZeroRect : [self backingAlignedRect:jl::cg(meter) options:NSAlignAllEdgesOutward];
    _barsView.hidden = meter.empty();
    _barsView.frame = strip;
    _barsView.boundsOrigin = strip.origin;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _traceLayer.hidden = plot.empty();
    _traceLayer.frame = jl::cg(plot);
    [CATransaction commit];
    // Another resolution starts empty.
    if (!_engine->lit()) _traceLayer.contents = nil;
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self updateLayout];
    [self redrawAll];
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
    _engine->recolour();
}

#pragma mark - Trace

- (void)presentTrace {
    if (!_engine->lit()) {
        _traceLayer.contents = nil;
        return;
    }
    const size_t side = (size_t)_engine->side();
    NSMutableData *pixels = [NSMutableData dataWithLength:side * side * 4];
    if (!pixels) return;
    _engine->render((uint8_t *)pixels.mutableBytes, fb2k_ui::isDarkMode(),
                    [from = _colorSpace, to = _imageColorSpace](std::span<uint32_t> px) { matchPixels(px, from, to); });

    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(side, side, 8, 32, side * 4, _imageColorSpace,
                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast,
                                     provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (!image) return;
    _traceLayer.contents = (__bridge id)image;
    CGImageRelease(image);
}

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    jl::MacCanvas canvas([[NSGraphicsContext currentContext] CGContext], jl::MacCanvas::Y::Up);
    _picture->draw(canvas, *_engine, fb2k_ui::isDarkMode(), jl::rect(dirtyRect));
}

- (void)drawBars {
    jl::MacCanvas canvas([[NSGraphicsContext currentContext] CGContext], jl::MacCanvas::Y::Up);
    _picture->drawBars(canvas, *_engine, fb2k_ui::isDarkMode());
}

#pragma mark - Appearance changes

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    _engine->recolour();
    [self redrawAll];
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
