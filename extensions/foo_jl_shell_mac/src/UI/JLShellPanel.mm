//
//  JLShellPanel.mm
//  foo_jl_shell
//

#import "JLShellPanel.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellSlot.h"
#import "JLShellTheme.h"
#import "JLShellWindowChrome.h"

#import <QuartzCore/QuartzCore.h>

#include "../Core/ShellGeometry.h"

#pragma mark - Canvas

@implementation JLShellCanvasView

- (instancetype)initWithFrame:(NSRect)frameRect look:(jlshell::Look)look {
    if ((self = [super initWithFrame:frameRect])) {
        _look = look;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        if (look == jlshell::Look::Glass) {
            NSVisualEffectView* blur = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
            blur.material = NSVisualEffectMaterialUnderWindowBackground;
            blur.blendingMode = NSVisualEffectBlendingModeBehindWindow;
            blur.state = NSVisualEffectStateFollowsWindowActiveState;
            blur.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            [self addSubview:blur];
        } else {
            self.wantsLayer = YES;
            self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
        }
    }
    return self;
}

- (BOOL)wantsUpdateLayer {
    return _look == jlshell::Look::Solid;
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

@implementation JLShellPanelView

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        _look = jlshell::EffectiveLook();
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

- (void)setLook:(jlshell::EffectiveLook)look {
    if (_look == look) return;
    _look = look;
    self.needsDisplay = YES;
}

- (void)updateLayer {
    CALayer* layer = self.layer;
    layer.cornerRadius = _look.radius;
    layer.cornerCurve = kCACornerCurveContinuous;
    layer.masksToBounds = YES;  // the hosted slot takes the rounded corners
    const CGFloat scale = self.window.backingScaleFactor > 0 ? self.window.backingScaleFactor : 2;
    layer.borderWidth = 1.0 / scale;  // one device pixel, drawn inside, above the content
    const jlshell::EffectiveLook look = _look;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        layer.backgroundColor = JLShellPanelFillColor(look).CGColor;
        layer.borderColor = JLShellHairlineColor(look.clear).CGColor;
    }];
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

void JLShellRestylePanels(NSView* view, const jlshell::EffectiveLook& look) {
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
}

- (instancetype)initWithLook:(const jlshell::EffectiveLook&)look {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _look = look;
    }
    return self;
}

- (instancetype)initWithElementName:(NSString*)elementName
                               slot:(NSString*)slot
                               look:(const jlshell::EffectiveLook&)look {
    if ((self = [self initWithLook:look])) {
        _slotController = [[JLShellSlotViewController alloc] initWithElementName:elementName slot:slot];
    }
    return self;
}

- (void)loadView {
    JLShellPanelView* panel = [[JLShellPanelView alloc] initWithFrame:NSMakeRect(0, 0, 240, 240)];
    panel.look = _look;
    self.view = panel;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (_slotController) [self showChild:_slotController];  // instantiates the element
}

- (void)setLook:(jlshell::EffectiveLook)look {
    _look = look;
    if (self.viewLoaded) ((JLShellPanelView*)self.view).look = look;
}

- (void)showChild:(NSViewController*)child {
    NSViewController* old = _child;
    _child = child;
    if (old) {
        [old.view removeFromSuperview];  // disappear callbacks while still a child
        [old removeFromParentViewController];
    }
    if (child) {
        [self addChildViewController:child];
        JLShellPinView(child.view, self.view);
    }
}

@end
