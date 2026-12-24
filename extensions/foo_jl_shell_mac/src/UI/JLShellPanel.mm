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

#import <QuartzCore/QuartzCore.h>

#include "shell/ShellGeometry.h"

#include <cmath>
#include <vector>

#pragma mark - Canvas

// One window-wide tint over the native blur. Hosted components keep their
// own surfaces and an opaque panel never picks up this colour.
@interface JLShellGlassTint : NSView
@end

@implementation JLShellGlassTint
- (void)drawRect:(NSRect)dirtyRect {
    if (JLShellIncreaseContrast()) return;
    NSGradient* gradient = [[NSGradient alloc] initWithColors:@[
        [NSColor colorWithSRGBRed:0.23 green:0.52 blue:0.89 alpha:0.21],
        [NSColor colorWithSRGBRed:0.39 green:0.37 blue:0.76 alpha:0.09],
        [NSColor colorWithSRGBRed:0.86 green:0.49 blue:0.29 alpha:0.17]
    ]];
    [gradient drawInRect:self.bounds angle:-32];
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

/// A continuous corner (the layer's kCACornerCurveContinuous, as SwiftUI's
/// continuous RoundedRectangle draws it): three cubic curves from
/// kContinuousExtent radii along one edge to as far along the other. Each
/// point is (along the edge the corner is entered from, along the edge it
/// leaves by), in radii from the vertex; the curve is symmetric.
static const CGFloat kContinuousExtent = 1.528665;
static const CGFloat kContinuousCurve[3][3][2] = {
    {{1.088490, 0}, {0.868407, 0}, {0.631494, 0.074911}},
    {{0.372824, 0.169060}, {0.169060, 0.372824}, {0.074911, 0.631494}},
    {{0, 0.868407}, {0, 1.088490}, {0, kContinuousExtent}},
};

/// `outline` (core/shell/ShellGeometry.h, y down) as a path in a layer `height`
/// tall, y up unless `flipped`. Each corner is a circular arc of its radius,
/// or continuous for the panel's own corners where the edges have room for
/// that curve's longer run (they always do on a panel of any real size).
static CGPathRef JLShellCreateOutlinePath(const std::vector<jl::shell::OutlineVertex>& outline, CGFloat height, BOOL flipped) {
    CGMutablePathRef path = CGPathCreateMutable();
    const size_t count = outline.size();
    if (count < 3) return path;
    const auto point = [&](CGFloat x, CGFloat y) { return CGPointMake(x, flipped ? y : height - y); };
    const auto length = [](const jl::shell::OutlineVertex& a, const jl::shell::OutlineVertex& b) {
        return (CGFloat)(std::abs(b.x - a.x) + std::abs(b.y - a.y));
    };
    // How far each corner reaches along its edges.
    std::vector<CGFloat> reach(count);
    std::vector<bool> continuous(count);
    for (size_t i = 0; i < count; ++i) {
        continuous[i] = outline[i].own && outline[i].radius > 0;
        reach[i] = (CGFloat)outline[i].radius * (continuous[i] ? kContinuousExtent : 1);
    }
    for (size_t i = 0; i < count; ++i) {
        if (!continuous[i]) continue;
        const size_t before = (i + count - 1) % count, after = (i + 1) % count;
        if (reach[i] + reach[before] > length(outline[before], outline[i]) ||
            reach[i] + reach[after] > length(outline[i], outline[after])) {
            continuous[i] = false;  // no room: the plain arc, which always fits
            reach[i] = (CGFloat)outline[i].radius;
        }
    }

    // From where the last corner ends on the closing edge, corner by corner.
    const jl::shell::OutlineVertex& last = outline[count - 1];
    const jl::shell::OutlineVertex& first = outline[0];
    const CGFloat towardX = (CGFloat)((first.x > last.x) - (first.x < last.x));
    const CGFloat towardY = (CGFloat)((first.y > last.y) - (first.y < last.y));
    const CGPoint start = point((CGFloat)last.x + reach[count - 1] * towardX, (CGFloat)last.y + reach[count - 1] * towardY);
    CGPathMoveToPoint(path, NULL, start.x, start.y);
    for (size_t i = 0; i < count; ++i) {
        const jl::shell::OutlineVertex& before = outline[(i + count - 1) % count];
        const jl::shell::OutlineVertex& vertex = outline[i];
        const jl::shell::OutlineVertex& after = outline[(i + 1) % count];
        // Unit vectors from the vertex back along the edge it is entered
        // from, and on along the edge it leaves by (y down).
        const CGFloat backX = (CGFloat)((before.x > vertex.x) - (before.x < vertex.x));
        const CGFloat backY = (CGFloat)((before.y > vertex.y) - (before.y < vertex.y));
        const CGFloat onX = (CGFloat)((after.x > vertex.x) - (after.x < vertex.x));
        const CGFloat onY = (CGFloat)((after.y > vertex.y) - (after.y < vertex.y));
        const CGFloat r = (CGFloat)vertex.radius;
        const auto at = [&](CGFloat back, CGFloat on) {
            return point((CGFloat)vertex.x + r * (back * backX + on * onX), (CGFloat)vertex.y + r * (back * backY + on * onY));
        };
        if (r <= 0) {
            const CGPoint corner = point((CGFloat)vertex.x, (CGFloat)vertex.y);
            CGPathAddLineToPoint(path, NULL, corner.x, corner.y);
        } else if (continuous[i]) {
            const CGPoint entry = at(kContinuousExtent, 0);
            CGPathAddLineToPoint(path, NULL, entry.x, entry.y);
            for (const auto& curve : kContinuousCurve) {
                const CGPoint c1 = at(curve[0][0], curve[0][1]);
                const CGPoint c2 = at(curve[1][0], curve[1][1]);
                const CGPoint end = at(curve[2][0], curve[2][1]);
                CGPathAddCurveToPoint(path, NULL, c1.x, c1.y, c2.x, c2.y, end.x, end.y);
            }
        } else {
            const CGPoint corner = point((CGFloat)vertex.x, (CGFloat)vertex.y);
            const CGPoint exit = at(0, 1);
            CGPathAddArcToPoint(path, NULL, corner.x, corner.y, exit.x, exit.y, r);
        }
    }
    CGPathCloseSubpath(path);
    return path;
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
    const NSRect bounds = self.bounds;
    const std::vector<jl::shell::OutlineVertex> outline =
        jl::shell::notchedOutline(NSWidth(bounds), NSHeight(bounds), look.radius, JLShellNotchFromSize(_leadingNotch),
                                JLShellNotchFromSize(_trailingNotch));
    // One device pixel wide, just inside the outline, like the border.
    const CGFloat hairline = 1.0 / scale;
    CGPathRef fillPath = JLShellCreateOutlinePath(outline, NSHeight(bounds), self.isFlipped);
    CGPathRef hairlinePath =
        JLShellCreateOutlinePath(jl::shell::insetOutline(outline, hairline / 2), NSHeight(bounds), self.isFlipped);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAShapeLayer* shape in @[_fillLayer, _hairlineLayer]) {
        shape.frame = layer.bounds;
        shape.contentsScale = scale;
    }
    _fillLayer.path = fillPath;
    _hairlineLayer.path = hairlinePath;
    _hairlineLayer.lineWidth = hairline;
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
