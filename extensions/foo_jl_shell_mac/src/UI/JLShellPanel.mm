//
//  JLShellPanel.mm
//  foo_jl_shell
//

#import "JLShellPanel.h"
#import "JLShellPages.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellSlot.h"
#import "JLShellTheme.h"
#import "JLShellWindowChrome.h"
#import "Bridge.h"

#import <QuartzCore/QuartzCore.h>

#include "shell/OutlinePath.h"
#include "shell/ShellPalette.h"

#pragma mark - Canvas

// One window-wide tint over the native blur. Hosted components keep their
// own surfaces and an opaque panel never picks up this colour.
@interface JLShellGlassTint : NSView
@end

@implementation JLShellGlassTint
- (void)drawRect:(NSRect)dirtyRect {
    if (JLShellIncreaseContrast()) return;
    NSMutableArray<NSColor*>* stops = [NSMutableArray array];
    for (const jl::Rgba& stop : jl::shell::glassTint()) [stops addObject:jl::colour({jl::Colour{stop}}, nil)];
    [[[NSGradient alloc] initWithColors:stops] drawInRect:self.bounds angle:jl::shell::kGlassTintAngle];
}
@end

@implementation JLShellCanvasView {
    JLShellGlassTint* _tint;
}

- (void)refreshTint {
    _tint.needsDisplay = YES;
}

- (instancetype)initWithFrame:(NSRect)frameRect look:(jl::shell::Look)look {
    if ((self = [super initWithFrame:frameRect])) {
        _look = look;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        if (look == jl::shell::Look::Glass) {
            NSVisualEffectView* blur = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
            blur.material = NSVisualEffectMaterialUnderWindowBackground;
            blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
            blur.state = NSVisualEffectStateFollowsWindowActiveState;
            blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [self addSubview:blur];
            _tint = [[JLShellGlassTint alloc] initWithFrame:self.bounds];
            _tint.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [self addSubview:_tint];
        } else {
            self.wantsLayer = YES;
            self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        }
    }
    return self;
}

- (BOOL)wantsUpdateLayer {
    return _look == jl::shell::Look::Solid;
}

- (void)updateLayer {
    CALayer* layer = self.layer;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        layer.backgroundColor = JLShellCanvasColor().CGColor;
    }];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

// One surface: the blur view inside never takes a click.
- (NSView*)hitTest:(NSPoint)point {
    return [super hitTest:point] ? self : nil;
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

- (void)mouseDown:(NSEvent*)event {
    if (self.dragsWindow) {
        JLShellPerformWindowDrag(self, event);
        return;
    }
    [super mouseDown:event];
}

@end

#pragma mark - Panel

/// `path` (y down) as the layers of `view` want it, y up unless flipped.
static CGPathRef JLShellCreateLayerPath(jl::Path path, NSView* view) CF_RETURNS_RETAINED {
    if (!view.isFlipped) {
        const double height = NSHeight(view.bounds);
        for (jl::PathSegment& segment : path) {
            for (jl::Point* point : {&segment.a, &segment.b, &segment.c}) point->y = height - point->y;
        }
    }
    return jl::newPath(path);
}

static jl::shell::Notch JLShellNotchFromSize(NSSize size) {
    return jl::shell::Notch{size.width, size.height};
}

/// A shape layer that never animates a change.
static CAShapeLayer* JLShellMakeShapeLayer(CGFloat zPosition) {
    CAShapeLayer* shape = [CAShapeLayer layer];
    shape.zPosition = zPosition;
    NSNull* none = NSNull.null;
    shape.actions = @{@"path": none, @"bounds": none, @"position": none, @"fillColor": none, @"strokeColor": none,
                      @"lineWidth": none, @"contentsScale": none, @"hidden": none};
    return shape;
}

@implementation JLShellPanelView {
    CAShapeLayer* _fillLayer;      // notched only: the fill, behind the content (zPosition -1)
    CAShapeLayer* _hairlineLayer;  // notched only: the hairline, above the content (zPosition 1)
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        _look = jl::shell::EffectiveLook();
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        JLShellMakeFlexible(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (BOOL)wantsUpdateLayer {
    return YES;
}

- (void)setLook:(jl::shell::EffectiveLook)look {
    if (_look == look) return;
    _look = look;
    self.needsDisplay = YES;
}

- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing {
    if (NSEqualSizes(leading, _leadingNotch) && NSEqualSizes(trailing, _trailingNotch)) return;
    _leadingNotch = leading;
    _trailingNotch = trailing;
    self.needsDisplay = YES;
}

- (BOOL)isNotched {
    return !JLShellNotchFromSize(_leadingNotch).empty() || !JLShellNotchFromSize(_trailingNotch).empty();
}

// The outline follows the size (updateLayer runs in the same pass as the
// layout, so a live resize keeps the shapes in step).
- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed && [self isNotched]) self.needsDisplay = YES;
}

- (void)updateLayer {
    CALayer* layer = self.layer;
    layer.cornerRadius = _look.radius;
    layer.cornerCurve = kCACornerCurveContinuous;
    layer.masksToBounds = YES;  // the hosted slot takes the rounded corners
    const CGFloat scale = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 2;
    const jl::shell::EffectiveLook look = _look;
    if (![self isNotched]) {
        [_fillLayer removeFromSuperlayer];
        [_hairlineLayer removeFromSuperlayer];
        _fillLayer = nil;
        _hairlineLayer = nil;
        layer.borderWidth = 1.0 / scale;  // one device pixel, drawn inside, above the content
        [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
            layer.backgroundColor = JLShellPanelFillColor(look).CGColor;
            layer.borderColor = JLShellHairlineColor(look.clear).CGColor;
        }];
        return;
    }

    // Notched: the layer draws nothing itself; the shapes follow the outline.
    layer.borderWidth = 0;
    layer.backgroundColor = nil;
    if (!_fillLayer) {
        _fillLayer = JLShellMakeShapeLayer(-1);
        _hairlineLayer = JLShellMakeShapeLayer(1);
        _hairlineLayer.fillColor = nil;
    }
    if (_fillLayer.superlayer != layer) {  // first time, or a new backing layer
        [layer addSublayer:_fillLayer];
        [layer addSublayer:_hairlineLayer];
    }
    const jl::shell::NotchedPanel shapes = jl::shell::notchedPanel(
        jl::size(self.bounds.size), look.radius, {JLShellNotchFromSize(_leadingNotch), JLShellNotchFromSize(_trailingNotch)}, scale);
    CGPathRef fillPath = JLShellCreateLayerPath(shapes.fill, self);
    CGPathRef hairlinePath = JLShellCreateLayerPath(shapes.hairline, self);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAShapeLayer* shape in @[_fillLayer, _hairlineLayer]) {
        shape.frame = layer.bounds;
        shape.contentsScale = scale;
    }
    _fillLayer.path = fillPath;
    _hairlineLayer.path = hairlinePath;
    _hairlineLayer.lineWidth = shapes.hairlineWidth;
    CAShapeLayer* fill = _fillLayer;
    CAShapeLayer* stroke = _hairlineLayer;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        fill.fillColor = JLShellPanelFillColor(look).CGColor;
        stroke.strokeColor = JLShellHairlineColor(look.clear).CGColor;
    }];
    [CATransaction commit];
    CGPathRelease(fillPath);
    CGPathRelease(hairlinePath);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsDisplay = YES;
}

@end

void JLShellRestylePanels(NSView* view, const jl::shell::EffectiveLook& look) {
    if ([view isKindOfClass:[JLShellSlotView class]]) return;
    if ([view isKindOfClass:[JLShellPanelView class]]) {
        JLShellPanelView* panel = (JLShellPanelView*)view;
        panel.look = look;
        // Also when unchanged: the hairline follows Increase Contrast.
        panel.needsDisplay = YES;
    }
    for (NSView* subview in view.subviews) JLShellRestylePanels(subview, look);
}

#pragma mark - Panel controller

@implementation JLShellPanelViewController {
    NSViewController* _child;
    NSSize _leadingNotch;
    NSSize _trailingNotch;
}

- (instancetype)initWithLook:(const jl::shell::EffectiveLook&)look {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _look = look;
    }
    return self;
}

- (instancetype)initWithElementName:(NSString*)elementName
                               slot:(NSString*)slot
                               look:(const jl::shell::EffectiveLook&)look {
    if ((self = [self initWithLook:look])) {
        _slotController = [[JLShellSlotViewController alloc] initWithElementName:elementName slot:slot];
    }
    return self;
}

- (void)loadView {
    JLShellPanelView* panel = [[JLShellPanelView alloc] initWithFrame:NSMakeRect(0, 0, 240, 240)];
    panel.look = _look;
    [panel setLeadingNotch:_leadingNotch trailingNotch:_trailingNotch];
    self.view = panel;
}

- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing {
    _leadingNotch = leading;
    _trailingNotch = trailing;
    if (self.viewLoaded) [(JLShellPanelView*)self.view setLeadingNotch:leading trailingNotch:trailing];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_slotController) [self showChild:_slotController];  // instantiates the element
}

- (void)setLook:(jl::shell::EffectiveLook)look {
    _look = look;
    if (self.viewLoaded) ((JLShellPanelView*)self.view).look = look;
    [self updatePageFinish];
}

- (void)updatePageFinish {
    if ([_child isKindOfClass:JLShellPagesViewController.class]) {
        ((JLShellPagesViewController*)_child).glassHeader = _look.look == jl::shell::Look::Glass;
    }
}

- (void)showChild:(NSViewController*)child {
    NSViewController* old = _child;
    _child = child;
    if (old) {
        [old.view removeFromSuperview];  // disappear callbacks while still a child
        [old removeFromParentViewController];
    }
    if (child) {
        [self updatePageFinish];
        [self addChildViewController:child];
        JLShellPinView(child.view, self.view);
    }
}

@end
