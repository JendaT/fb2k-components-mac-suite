//
//  LevelMeterView.mm
//  foo_jl_levelmeter_mac
//

#import "LevelMeterView.h"
#include "MacCanvas.h"
#include "Services.h"
#include "Bridge.h"
#include "levelmeter/MeterPicture.h"
#include "levelmeter/fb2k/MeterHost.h"
#include "../../../../shared/UIStyles.h"

using namespace jl::levelmeter;

// Transparent view over the meter for the parts that change every frame.
// The overlay view above it uses the same class.
@interface LevelMeterLiveView : NSView
@property (nonatomic, copy, nullable) void (^drawHandler)(void);
@end

@implementation LevelMeterLiveView
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }  // clicks go to the meter view
- (void)drawRect:(NSRect)dirtyRect {
    if (self.drawHandler) self.drawHandler();
}
@end

// The view draws the background, scales and names, which only change with
// the settings or the size; the live view above it draws the readings.
// Redrawing the scale text every frame cost more main-thread time than the
// readings themselves. The overlay view on top holds what the analog faces
// draw over their needles (pivot, glass, window shadow); it changes when the
// view does, not every frame.
@implementation LevelMeterView {
    MeterPicture _picture;
    std::shared_ptr<jl::TextMeasurer> _measurer;
    MeterDisplay _display;
    LevelMeterLiveView *_liveView;
    LevelMeterLiveView *_overlayView;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _measurer = jl::makeTextMeasurer();
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;

        _liveView = [[LevelMeterLiveView alloc] initWithFrame:self.bounds];
        _liveView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _liveView.wantsLayer = YES;
        _liveView.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        __weak typeof(self) weakSelf = self;
        _liveView.drawHandler = ^{ [weakSelf drawPass:Pass::Live]; };
        [self addSubview:_liveView];

        _overlayView = [[LevelMeterLiveView alloc] initWithFrame:self.bounds];
        _overlayView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        _overlayView.wantsLayer = YES;
        _overlayView.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        _overlayView.drawHandler = ^{ [weakSelf drawPass:Pass::Overlay]; };
        [self addSubview:_overlayView];

        [self reloadSettings];
    }
    return self;
}

- (BOOL)isFlipped { return YES; }   // the picture runs top-down
- (BOOL)isOpaque { return NO; }

- (void)reloadSettings {
    const std::optional<bool> pinned = pinnedDark(settings());
    [self redraw:_display.load(settings(), pinned ? *pinned : fb2k_ui::isDarkMode())];
}

- (void)showSnapshot:(const Snapshot &)snapshot {
    [self redraw:_display.show(snapshot)];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self redraw:{}];
}

- (void)redraw:(Layers)layers {
    if (layers.still) [self setNeedsDisplay:YES];
    if (layers.live) [_liveView setNeedsDisplay:YES];
    if (layers.overlay) [_overlayView setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [self drawPass:Pass::Static];
}

- (void)drawPass:(Pass)pass {
    jl::MacCanvas canvas(NSGraphicsContext.currentContext.CGContext, jl::MacCanvas::Y::Down);
    _picture.draw(canvas, *_measurer, jl::rect(self.bounds), _display.settings(), _display.snapshot(), pass);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self reloadSettings];
}

#pragma mark - Mouse

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];  // ctrl-click opens the context menu
        return;
    }
    const NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (![self.delegate levelMeterView:self clicked:_picture.hitTest(jl::point(p))]) [super mouseDown:event];
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self.delegate respondsToSelector:@selector(levelMeterViewRequestsContextMenu:atPoint:)]) {
        [self.delegate levelMeterViewRequestsContextMenu:self atPoint:pt];
    } else {
        [super rightMouseDown:event];
    }
}

@end
