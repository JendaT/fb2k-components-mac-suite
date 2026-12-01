//
//  JLShellTransport.mm
//  foo_jl_shell
//

#import "JLShellTransport.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellPanel.h"
#import "JLShellSlot.h"

#include "../Core/ShellGeometry.h"

#import "JLShellWindowChrome.h"

NSString* const JLShellTopRowGuideIdentifier = @"jlshell.topRow";

NSLayoutGuide* JLShellTopRowGuide(NSView* root) {
    for (NSLayoutGuide* guide in root.layoutGuides) {
        if ([guide.identifier isEqualToString:JLShellTopRowGuideIdentifier]) return guide;
    }
    return nil;
}

NSArray<NSLayoutConstraint*>* JLShellTopOffsetConstraints(NSView* view, NSView* root) {
    if (NSLayoutGuide* guide = JLShellTopRowGuide(root)) {
        NSLayoutConstraint* onGuide = [view.topAnchor constraintEqualToAnchor:guide.topAnchor];
        onGuide.priority = 999;
        return @[onGuide];
    }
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

/// The band's root, a plain container for the surface and the content:
/// flexible, and the shell menu for a right-click nothing inside handles.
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
@property (nonatomic) BOOL footer;  // the controls alone in columnFooterSlot
@property (nonatomic) BOOL dragsWindow;  // Compact: empty space drags the window
@property (nonatomic, weak, nullable) NSView* controlsSlot;
@property (nonatomic, weak, nullable) NSView* seekbarSlot;
@end

@implementation JLShellBandContentView

- (void)mouseDown:(NSEvent*)event {
    if (self.dragsWindow) {
        JLShellPerformWindowDrag(self, event);
        return;
    }
    [super mouseDown:event];
}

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
    if (self.footer) {
        [self placeSlot:self.controlsSlot frame:jlshell::columnFooterSlot(NSWidth(self.bounds))];
        return;
    }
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
    jlshell::Column _column;  // a footer's column
    NSView* _surfaceView;
    JLShellBandContentView* _contentView;
    NSArray<NSLayoutConstraint*>* _placement;
    NSLayoutConstraint* _heightConstraint;  // a band's (not a footer's) height
    NSArray<NSLayoutConstraint*>* _stripAccessoryConstraints;
}

- (instancetype)initWithControls:(NSString*)controls
                         seekbar:(NSString*)seekbar
                            edge:(jlshell::Edge)edge
                           style:(const jlshell::BandStyle&)style {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _controls = [controls copy];
        _seekbar = [seekbar copy];
        _edge = edge;
        _style = style;
    }
    return self;
}

- (instancetype)initFooterWithControls:(NSString*)controls
                                column:(jlshell::Column)column
                                 style:(const jlshell::BandStyle&)style {
    if ((self = [self initWithControls:controls seekbar:nil edge:jlshell::Edge::Bottom style:style])) {
        _footer = YES;
        _column = column;
    }
    return self;
}

- (void)loadView {
    const CGFloat height = _footer ? jlshell::kColumnFooterHeight : jlshell::bandHeight(_edge);
    self.view = [[JLShellBandView alloc] initWithFrame:NSMakeRect(0, 0, _footer ? 320 : 800, height)];
}

- (NSString*)edgeName {
    if (_footer) return [NSString stringWithFormat:@"%s footer", jlshell::columnName(_column)];
    return _edge == jlshell::Edge::Top ? @"top band" : @"bottom bar";
}

- (BOOL)holdsControls:(NSString*)controls seekbar:(NSString*)seekbar {
    return [(_controls ?: @"") isEqualToString:controls ?: @""] && [(_seekbar ?: @"") isEqualToString:seekbar ?: @""];
}

/// The surface for `style`, filling the band. Liquid Glass gets no content
/// view: the content is an ordinary sibling above it (NSGlassEffectView.h
/// defines a z-order only for the glass's own content view), so swapping the
/// surface never moves the hosted views.
- (NSView*)makeSurfaceView:(const jlshell::BandStyle&)style {
    const jlshell::BandSurface surface = style.surface;
    const NSRect bounds = self.view.bounds;
    NSView* view = nil;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (surface == jlshell::BandSurface::LiquidGlass) {
        if (@available(macOS 26.0, *)) {
            NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:bounds];
            glass.style = style.clear ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
            glass.cornerRadius = style.radius;
            view = glass;
        }
    }
#endif
    if (!view && (surface == jlshell::BandSurface::GlassFill || surface == jlshell::BandSurface::SolidFill)) {
        JLShellPanelView* fill = [[JLShellPanelView alloc] initWithFrame:bounds];
        jlshell::EffectiveLook look;
        look.look = surface == jlshell::BandSurface::SolidFill ? jlshell::Look::Solid : jlshell::Look::Glass;
        look.radius = style.radius;
        look.clear = style.clear;
        fill.look = look;
        view = fill;
    }
    if (!view) {
        // Vibrancy, and Liquid Glass on a system without it: 0.2.0's surface.
        NSVisualEffectView* vibrancy = [[NSVisualEffectView alloc] initWithFrame:bounds];
        vibrancy.material = NSVisualEffectMaterialHeaderView;
        vibrancy.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        vibrancy.state = NSVisualEffectStateFollowsWindowActiveState;
        vibrancy.wantsLayer = YES;
        vibrancy.layer.cornerRadius = jlshell::kRadius;
        vibrancy.layer.masksToBounds = YES;
        view = vibrancy;
    }
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
}

/// For log lines: "liquid glass", "liquid glass, clear, radius 18".
static NSString* JLShellBandStyleText(const jlshell::BandStyle& style) {
    NSMutableString* text = [NSMutableString stringWithUTF8String:jlshell::surfaceName(style.surface)];
    if (style.clear) [text appendString:@", clear"];
    if (style.radius != jlshell::kRadius) [text appendFormat:@", radius %.0f", style.radius];
    return text;
}

- (void)setStyle:(jlshell::BandStyle)style {
    if (style == _style) return;
    _style = style;
    if (!self.isViewLoaded || !_surfaceView) return;
    NSView* replacement = [self makeSurfaceView:style];
    [self.view replaceSubview:_surfaceView with:replacement];  // keeps index 0
    _surfaceView = replacement;
    JLShellLog([NSString stringWithFormat:@"band: %@ surface %@", [self edgeName], JLShellBandStyleText(style)]);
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
    NSView* band = self.view;

    _surfaceView = [self makeSurfaceView:_style];
    [band addSubview:_surfaceView];  // subview 0

    // A footer clips: its slot may be wider than a narrow column allows.
    if (_footer) band.clipsToBounds = YES;

    JLShellBandContentView* content = [[JLShellBandContentView alloc] initWithFrame:band.bounds];
    content.edge = _edge;
    content.footer = _footer;
    content.dragsWindow = _dragsWindow;
    _contentView = content;
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [band addSubview:content];  // subview 1, above the surface

    content.controlsSlot = [self addSlotForElement:_controls toContent:content];
    content.seekbarSlot = [self addSlotForElement:_seekbar toContent:content];

    NSMutableArray<NSString*>* regions = [NSMutableArray array];
    if (_controls.length) [regions addObject:_controls];
    if (_seekbar.length) [regions addObject:_seekbar];
    JLShellLog([NSString stringWithFormat:@"band: %@ (%@), %@ surface", [self edgeName],
                [regions componentsJoinedByString:@", "], JLShellBandStyleText(_style)]);
}

- (void)placeInView:(NSView*)root {
    NSView* band = self.view;
    band.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:band];

    if (_footer) {
        NSArray<NSLayoutConstraint*>* constraints = @[
            [band.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
            [band.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
            [band.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
            [band.heightAnchor constraintEqualToConstant:jlshell::kColumnFooterHeight],
        ];
        for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
        [NSLayoutConstraint activateConstraints:constraints];
        _placement = constraints;
        return;
    }

    _heightConstraint = [band.heightAnchor constraintEqualToConstant:[self bandHeightNow]];
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [band.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:jlshell::kGap],
        [band.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-jlshell::kGap],
        _heightConstraint,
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
    _heightConstraint = nil;
    if (self.isViewLoaded) [self.view removeFromSuperview];
}

#pragma mark - Compact (P13c)

/// The edge's height, with the strip for a top band.
- (CGFloat)bandHeightNow {
    return _edge == jlshell::Edge::Top ? jlshell::bandHeight(_edge, _compactStrip) : jlshell::bandHeight(_edge);
}

- (void)setCompactStrip:(CGFloat)compactStrip {
    const CGFloat strip = (_edge == jlshell::Edge::Top && !_footer) ? MAX(0, compactStrip) : 0;
    if (strip == _compactStrip) return;
    _compactStrip = strip;
    _heightConstraint.constant = [self bandHeightNow];
}

- (void)setDragsWindow:(BOOL)dragsWindow {
    _dragsWindow = dragsWindow;
    _contentView.dragsWindow = dragsWindow;
}

- (void)setStripAccessory:(NSView*)view centerFromTop:(CGFloat)centerFromTop {
    if (view != _stripAccessory) {
        if (_stripAccessory.superview == _contentView) [_stripAccessory removeFromSuperview];  // its constraints go with it
        _stripAccessoryConstraints = nil;
        _stripAccessory = view;
    }
    if (!view || !self.isViewLoaded) return;
    if (view.superview != _contentView) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [_contentView addSubview:view];
        NSLayoutConstraint* trailing = [view.trailingAnchor constraintEqualToAnchor:_contentView.trailingAnchor
                                                                           constant:-jlshell::kGap];
        NSLayoutConstraint* centre = [view.centerYAnchor constraintEqualToAnchor:_contentView.topAnchor constant:centerFromTop];
        trailing.priority = 999;
        centre.priority = 999;
        _stripAccessoryConstraints = @[trailing, centre];
        [NSLayoutConstraint activateConstraints:_stripAccessoryConstraints];
    } else if (_stripAccessoryConstraints.count == 2) {
        _stripAccessoryConstraints[1].constant = centerFromTop;
    }
}

@end
