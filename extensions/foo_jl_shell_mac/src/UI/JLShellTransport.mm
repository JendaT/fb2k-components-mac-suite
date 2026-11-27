//
//  JLShellTransport.mm
//  foo_jl_shell
//

#import "JLShellTransport.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellSlot.h"

#include "../Core/ShellGeometry.h"

NSArray<NSLayoutConstraint*>* JLShellTopOffsetConstraints(NSView* view, NSView* root) {
    NSLayoutConstraint* belowTop = [view.topAnchor constraintGreaterThanOrEqualToAnchor:root.topAnchor
                                                                               constant:jlshell::kGap];
    NSLayoutConstraint* belowTitlebar =
        [view.topAnchor constraintGreaterThanOrEqualToAnchor:root.safeAreaLayoutGuide.topAnchor];
    NSLayoutConstraint* atGap = [view.topAnchor constraintEqualToAnchor:root.topAnchor constant:jlshell::kGap];
    belowTop.priority = 999;
    belowTitlebar.priority = 999;
    atGap.priority = 500;
    return @[belowTop, belowTitlebar, atGap];
}

#pragma mark - Views

/// The band's root: flexible, and the shell menu for a right-click nothing
/// inside handles.
@interface JLShellBandView : NSView
@end

@implementation JLShellBandView

- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        JLShellMakeFlexible(self);
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    return JLShellMenuFor(self) ?: [super menuForEvent:event];
}

@end

/// Places the slots by frame, from jlshell::bandSlots, so the geometry has
/// one source that the tests cover.
@interface JLShellBandContentView : NSView
@property (nonatomic) jlshell::Edge edge;
@property (nonatomic, weak, nullable) NSView* controlsSlot;
@property (nonatomic, weak, nullable) NSView* seekbarSlot;
@end

@implementation JLShellBandContentView

- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed) self.needsLayout = YES;
}

- (void)placeSlot:(NSView*)slot frame:(const std::optional<jlshell::SlotFrame>&)frame {
    if (!slot) return;
    NSRect rect = frame ? NSMakeRect(frame->x, frame->y, frame->width, frame->height) : NSZeroRect;
    rect = [self backingAlignedRect:rect options:NSAlignAllEdgesNearest];
    if (!NSEqualRects(slot.frame, rect)) slot.frame = rect;
}

- (void)layout {
    [super layout];
    const jlshell::BandSlots slots =
        jlshell::bandSlots(NSWidth(self.bounds), self.edge, self.controlsSlot != nil, self.seekbarSlot != nil);
    [self placeSlot:self.controlsSlot frame:slots.controls];
    [self placeSlot:self.seekbarSlot frame:slots.seekbar];
}

@end

#pragma mark - Controller

@implementation JLShellBandViewController {
    NSString* _controls;
    NSString* _seekbar;
    NSArray<NSLayoutConstraint*>* _placement;
}

- (instancetype)initWithControls:(NSString*)controls seekbar:(NSString*)seekbar edge:(jlshell::Edge)edge {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _controls = [controls copy];
        _seekbar = [seekbar copy];
        _edge = edge;
    }
    return self;
}

- (void)loadView {
    self.view = [[JLShellBandView alloc] initWithFrame:NSMakeRect(0, 0, 800, jlshell::bandHeight(_edge))];
}

- (NSString*)edgeName {
    return _edge == jlshell::Edge::Top ? @"top band" : @"bottom bar";
}

// The surface. Its content view is pinned to the surface's edges with
// constraints, whatever view hierarchy the glass builds internally.
- (NSView*)makeSurfaceWithContent:(NSView*)content {
    content.translatesAutoresizingMaskIntoConstraints = NO;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:self.view.bounds];
        glass.cornerRadius = jlshell::kRadius;
        glass.contentView = content;
        if ([content isDescendantOf:glass]) {
            // The glass decides where the content view lives; only add constraints.
            JLShellPinEdges(content, glass);
        } else {
            // Not in the hierarchy yet, so constraints to the glass would throw.
            content.translatesAutoresizingMaskIntoConstraints = YES;
            content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            content.frame = glass.bounds;
        }
        return glass;
    }
#endif
    NSVisualEffectView* vibrancy = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
    vibrancy.material = NSVisualEffectMaterialHeaderView;
    vibrancy.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    vibrancy.state = NSVisualEffectStateFollowsWindowActiveState;
    vibrancy.wantsLayer = YES;
    vibrancy.layer.cornerRadius = jlshell::kRadius;
    vibrancy.layer.masksToBounds = YES;
    JLShellPinView(content, vibrancy);
    return vibrancy;
}

- (nullable NSView*)addSlotForElement:(NSString*)element toContent:(NSView*)content {
    if (element.length == 0) return nil;
    JLShellSlotViewController* slot =
        [[JLShellSlotViewController alloc] initWithElementName:element slot:@(jlshell::slotFor(_edge))];
    [self addChildViewController:slot];
    NSView* view = slot.view;
    view.autoresizingMask = NSViewNotSizable;  // placed by frame in -layout
    [content addSubview:view];
    return view;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    JLShellBandContentView* content = [[JLShellBandContentView alloc] initWithFrame:self.view.bounds];
    content.edge = _edge;
    NSView* surface = [self makeSurfaceWithContent:content];
    JLShellPinView(surface, self.view);

    content.controlsSlot = [self addSlotForElement:_controls toContent:content];
    content.seekbarSlot = [self addSlotForElement:_seekbar toContent:content];

    NSMutableArray<NSString*>* regions = [NSMutableArray array];
    if (_controls.length) [regions addObject:_controls];
    if (_seekbar.length) [regions addObject:_seekbar];
    JLShellLog([NSString stringWithFormat:@"band: %@ (%@), %@ surface", [self edgeName],
                [regions componentsJoinedByString:@", "],
                [surface isKindOfClass:[NSVisualEffectView class]] ? @"vibrancy" : @"glass"]);
}

- (void)placeInView:(NSView*)root {
    NSView* band = self.view;
    band.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:band];

    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [band.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:jlshell::kGap],
        [band.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-jlshell::kGap],
        [band.heightAnchor constraintEqualToConstant:jlshell::bandHeight(_edge)],
    ]];
    if (_edge != jlshell::Edge::Top) {
        [constraints addObject:[band.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-jlshell::kGap]];
    }
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    if (_edge == jlshell::Edge::Top) [constraints addObjectsFromArray:JLShellTopOffsetConstraints(band, root)];

    [NSLayoutConstraint activateConstraints:constraints];
    _placement = constraints;
}

- (void)removeFromView {
    if (_placement) [NSLayoutConstraint deactivateConstraints:_placement];
    _placement = nil;
    if (self.isViewLoaded) [self.view removeFromSuperview];
}

@end
