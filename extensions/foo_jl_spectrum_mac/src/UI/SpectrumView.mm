//
//  SpectrumView.mm
//  foo_jl_spectrum_mac
//

#import "SpectrumView.h"
#import <QuartzCore/QuartzCore.h>
#include "../Integration/SpectrumServices.h"
#include "../../../../shared/UIStyles.h"
#include "Bridge.h"
#include "MacCanvas.h"
#include "Services.h"
#include "spectrum/PanelMenu.h"
#include "spectrum/SpectrumPicture.h"

namespace {

// Canvas through AppKit's paths and gradients. They come out a little unlike
// Core Graphics' own: an ellipse starts elsewhere, curves are flattened more
// coarsely, and a gradient's dithering falls differently.
class ViewCanvas final : public jl::Canvas {
public:
    explicit ViewCanvas(CGContextRef context) : _context(context), _canvas(context, jl::MacCanvas::Y::Up) {
        CGContextSaveGState(_context);
        CGContextSetFlatness(_context, NSBezierPath.defaultFlatness);
    }
    ~ViewCanvas() override { CGContextRestoreGState(_context); }

    void fill(const jl::Shape &s, const jl::Paint &p, const jl::Shadow *shadow) override {
        applyClip();
        const std::optional<jl::Shape> path = asPath(s);
        _canvas.fill(path ? *path : s, p, shadow);
    }
    void stroke(const jl::Shape &s, const jl::Paint &p, const jl::Stroke &how, const jl::Shadow *shadow) override {
        applyClip();
        const std::optional<jl::Shape> path = asPath(s);
        _canvas.stroke(path ? *path : s, p, how, shadow);
    }
    void text(std::string_view s, jl::Point corner, const jl::Font &font, const jl::Paint &p) override { applyClip(); _canvas.text(s, corner, font, p); }
    void pushClip(const jl::Shape &s) override { applyClip(); _clip = s; }
    void pushOffset(jl::Point by) override { applyClip(); _canvas.pushOffset(by); }
    void pop() override {
        if (_clip) _clip.reset();
        else _canvas.pop();
    }
    // One that fills a shape from edge to edge is NSGradient's own case, clip included.
    void gradient(const jl::Gradient &g) override {
        if (!_clip || !g.extendStart || g.stops.size() != 2) { applyClip(); _canvas.gradient(g); return; }
        if (!_gradient || g.stops != _stops) {
            _stops = g.stops;
            _gradient = [[NSGradient alloc] initWithColors:@[jl::colour({_stops[0].second, 1}, nil), jl::colour({_stops[1].second, 1}, nil)]
                                               atLocations:(const CGFloat[]){0.0, 1.0} colorSpace:NSColorSpace.displayP3ColorSpace];
        }
        const CGFloat angle = g.from.x == g.to.x ? 90.0 : 0.0;
        if (_clip->kind == jl::Shape::Kind::Rect) [_gradient drawInRect:jl::cg(_clip->rect) angle:angle];
        else [_gradient drawInBezierPath:bezier(*_clip) angle:angle];
    }

private:
    // Set only once something is drawn in it.
    void applyClip() {
        if (!_clip) return;
        const std::optional<jl::Shape> path = asPath(*_clip);
        _canvas.pushClip(path ? *path : *_clip);
        _clip.reset();
    }

    static NSBezierPath *bezier(const jl::Shape &s) {
        if (s.kind == jl::Shape::Kind::Rect) return [NSBezierPath bezierPathWithRect:jl::cg(s.rect)];
        if (s.kind == jl::Shape::Kind::Ellipse) return [NSBezierPath bezierPathWithOvalInRect:jl::cg(s.rect)];
        if (s.kind == jl::Shape::Kind::Rounded) return [NSBezierPath bezierPathWithRoundedRect:jl::cg(s.rect) xRadius:s.radius yRadius:s.radius];
        NSBezierPath *out = [NSBezierPath bezierPath];
        for (const jl::PathSegment &p : s.path) switch (p.kind) {
            case jl::PathSegment::Kind::Move: [out moveToPoint:jl::cg(p.a)]; break;
            case jl::PathSegment::Kind::Line: [out lineToPoint:jl::cg(p.a)]; break;
            case jl::PathSegment::Kind::Cubic: [out curveToPoint:jl::cg(p.c) controlPoint1:jl::cg(p.a) controlPoint2:jl::cg(p.b)]; break;
            case jl::PathSegment::Kind::Close: [out closePath]; break;
        }
        return out;
    }
    // What has round corners, as AppKit makes it; nothing for the others.
    static std::optional<jl::Shape> asPath(const jl::Shape &s) {
        if (s.kind == jl::Shape::Kind::Rect || s.kind == jl::Shape::Kind::Path || s.rect.empty()) return std::nullopt;
        using Kind = jl::PathSegment::Kind;
        NSBezierPath *path = bezier(s);
        jl::Path out;
        for (NSInteger i = 0; i < path.elementCount; ++i) {
            NSPoint p[3];
            switch ([path elementAtIndex:i associatedPoints:p]) {
                case NSBezierPathElementMoveTo: out.push_back({Kind::Move, jl::point(p[0]), {}, {}}); break;
                case NSBezierPathElementLineTo: out.push_back({Kind::Line, jl::point(p[0]), {}, {}}); break;
                case NSBezierPathElementClosePath: out.push_back({Kind::Close, {}, {}, {}}); break;
                default: out.push_back({Kind::Cubic, jl::point(p[0]), jl::point(p[1]), jl::point(p[2])}); break;
            }
        }
        return jl::Shape::of(std::move(out));
    }

    const CGContextRef _context;
    jl::MacCanvas _canvas;
    std::optional<jl::Shape> _clip;               // pushed, but not set yet
    std::vector<std::pair<double, jl::Colour>> _stops;   // of _gradient: the bars of a frame share one
    NSGradient *_gradient = nil;
};

}

@implementation SpectrumView {
    std::unique_ptr<jl::spectrum::SpectrumPicture> _picture;

    // Readout under the mouse while it is over the plot.
    BOOL     _hovering;
    NSPoint  _mouse;
    NSTrackingArea *_tracking;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        static const std::shared_ptr<jl::TextMeasurer> measurer = jl::makeTextMeasurer();
        _picture = std::make_unique<jl::spectrum::SpectrumPicture>(measurer);
        [self reloadSettings];
    }
    return self;
}

- (BOOL)isFlipped { return NO; }  // origin bottom-left: bars grow upward

- (void)setHostTransparent:(BOOL)on {
    _hostTransparent = on;
    _picture->setTransparent(on);
}

- (void)setIgnoresColourMode:(BOOL)on {
    _ignoresColourMode = on;
    _picture->setFollowsHost(on);
}

- (void)reloadSettings {
    _picture->apply(jl::spectrum::getViewSettings(*spectrumServices().settings));
    [self setNeedsDisplay:YES];
}

- (void)setSampleRate:(double)rate {
    if (_picture->setSampleRate(rate)) [self setNeedsDisplay:YES];
}

- (void)setBarsData:(const float *)bars
             shadow:(const float *)shadow
              peaks:(const float *)peaks
               side:(const float *)side
              count:(NSInteger)count {
    const size_t n = count > 0 ? (size_t)count : 0;
    _picture->setLevels({bars, n}, {shadow, n}, {peaks, n}, {side, side ? n : 0});
    [self setNeedsDisplay:YES];
}

- (void)clearBars {
    _picture->clearLevels();
    [self setNeedsDisplay:YES];
}

- (BOOL)isGlowing { return _picture->isGlowing(); }

- (NSInteger)autoBarCount {
    return _picture->barsFor(jl::size(self.bounds.size));
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    if (!_picture) return;   // from super's init
    const std::optional<int> count = _picture->fittingBars(jl::size(self.bounds.size));
    if (count && [self.delegate respondsToSelector:@selector(spectrumView:autoBarCountChanged:)]) {
        [self.delegate spectrumView:self autoBarCountChanged:*count];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    // An exception must not leave drawRect: - AppKit swallows it in the middle
    // of its display transaction, which can corrupt memory and crash
    // foobar2000 later. Log it and skip the frame instead.
    @try {
        jl::spectrum::SpectrumPicture::Frame frame{jl::size(self.bounds.size), self.window.backingScaleFactor, (bool)fb2k_ui::isDarkMode()};
        if (_hovering) frame.mouse = jl::point(_mouse);
        frame.now = CACurrentMediaTime();
        ViewCanvas canvas(NSGraphicsContext.currentContext.CGContext);
        _picture->draw(canvas, frame);
    } @catch (NSException *e) {
        NSLog(@"foo_jl_spectrum: drawing failed: %@", e);
    }
}

#pragma mark - Window changes

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    _hovering = NO;   // no mouseExited: when the view changes windows (full screen)
    if ([self.delegate respondsToSelector:@selector(spectrumViewDidMoveToWindow:)]) {
        [self.delegate spectrumViewDidMoveToWindow:self];
    }
}

- (void)viewDidHide {
    [super viewDidHide];
    _hovering = NO;   // nor when it is hidden (tab switch)
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    if ([self.delegate respondsToSelector:@selector(spectrumViewDidUnhide:)]) {
        [self.delegate spectrumViewDidUnhide:self];
    }
}

#pragma mark - Appearance changes

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

#pragma mark - Mouse

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)event {
    using jl::spectrum::PanelClick;
    const id<SpectrumViewDelegate> delegate = self.delegate;
    switch (jl::spectrum::clickOn(jl::pointer(event, self))) {
        case PanelClick::None: break;
        case PanelClick::ContextMenu: [self rightMouseDown:event]; break;
        case PanelClick::ResetPeaks:
            if ([delegate respondsToSelector:@selector(spectrumViewRequestsPeakReset:)]) [delegate spectrumViewRequestsPeakReset:self];
            break;
        case PanelClick::FullScreen:
            if ([delegate respondsToSelector:@selector(spectrumViewRequestsFullScreenToggle:)]) [delegate spectrumViewRequestsFullScreenToggle:self];
            break;
    }
}

// The readout follows the mouse while it is over the view.
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways |
                     NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:_tracking];
    // Rebuilt after layout changes, which can move the view from under a
    // still mouse without a mouseExited:.
    if (_hovering && self.window) {
        const NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
        if (!NSPointInRect(p, self.bounds)) _hovering = NO;
    }
}

- (void)mouseEntered:(NSEvent *)event {
    _hovering = YES;
    _mouse = [self convertPoint:event.locationInWindow fromView:nil];
    [self setNeedsDisplay:YES];
    [super mouseEntered:event];
}

- (void)mouseMoved:(NSEvent *)event {
    _hovering = YES;
    _mouse = [self convertPoint:event.locationInWindow fromView:nil];
    [self setNeedsDisplay:YES];
    [super mouseMoved:event];
}

- (void)mouseExited:(NSEvent *)event {
    _hovering = NO;
    [self setNeedsDisplay:YES];
    [super mouseExited:event];
}

#pragma mark - Context menu

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self.delegate respondsToSelector:@selector(spectrumViewRequestsContextMenu:atPoint:)]) {
        [self.delegate spectrumViewRequestsContextMenu:self atPoint:pt];
    } else {
        [super rightMouseDown:event];
    }
}

@end
