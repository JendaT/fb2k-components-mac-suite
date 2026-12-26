//
//  JLShellTransport.mm
//  foo_jl_shell
//

#import "JLShellTransport.h"
#import "JLShellHost.h"
#import "JLShellMenu.h"
#import "JLShellPanel.h"
#import "JLShellTheme.h"
#import "JLShellSlot.h"

#import "JLShellWindowChrome.h"

#include "Bridge.h"
#include "shell/ShellGeometry.h"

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
                                                                               constant:jl::shell::kGap];
    NSLayoutConstraint* belowTitlebar =
        [view.topAnchor constraintGreaterThanOrEqualToAnchor:root.safeAreaLayoutGuide.topAnchor];
    NSLayoutConstraint* atGap = [view.topAnchor constraintEqualToAnchor:root.topAnchor constant:jl::shell::kGap];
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

/// Places the slots by frame, from jl::shell::bandSlots, so the geometry has
/// one source that the tests cover.
@interface JLShellBandContentView : NSView
@property (nonatomic) jl::shell::Edge edge;
@property (nonatomic) BOOL idleWaveform;
@property (nonatomic) CGFloat controlsWidth;
@property (nonatomic) BOOL footer;  // the controls alone in columnFooterSlot
@property (nonatomic) BOOL dragsWindow;  // Compact: empty space drags the window
@property (nonatomic, weak, nullable) NSView* controlsSlot;
@property (nonatomic, weak, nullable) NSView* seekbarSlot;
@end

@implementation JLShellBandContentView

- (void)drawRect:(NSRect)dirtyRect {
    if (!self.idleWaveform) return;
    NSColor* tint = NSColor.secondaryLabelColor;
    NSDictionary* attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:jl::shell::kIdleLabelSize weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName: tint};
    NSString* text = jl::ns(jl::shell::kIdleLabel);
    const NSSize size = [text sizeWithAttributes:attrs];
    const auto label = jl::shell::idleLabel(NSWidth(self.bounds), NSHeight(self.bounds), size.width, size.height,
                                            1 / MAX(self.window.backingScaleFactor, 1));
    if (!label) return;
    const auto rect = [](const jl::shell::SlotFrame& f) { return NSMakeRect(f.x, f.y, f.width, f.height); };
    JLShellDrawSymbol(@"waveform", rect(label->symbol), tint);
    [text drawAtPoint:NSMakePoint(label->textX, label->textY) withAttributes:attrs];
    if (!label->lines) return;
    [NSColor.separatorColor setFill];
    for (const jl::shell::SlotFrame& line : label->line) {
        NSRectFillUsingOperation(rect(line), NSCompositingOperationSourceOver);
    }
}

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

- (void)placeSlot:(NSView*)slot frame:(const std::optional<jl::shell::SlotFrame>&)frame {
    if (!slot) return;
    NSRect rect = frame ? NSMakeRect(frame->x, frame->y, frame->width, frame->height) : NSZeroRect;
    rect = [self backingAlignedRect:rect options:NSAlignAllEdgesNearest];
    if (!NSEqualRects(slot.frame, rect)) slot.frame = rect;
}

- (void)layout {
    [super layout];
    if (self.footer) {
        [self placeSlot:self.controlsSlot frame:jl::shell::columnFooterSlot(NSWidth(self.bounds))];
        return;
    }
    const jl::shell::BandSlots slots =
        jl::shell::bandSlots(NSWidth(self.bounds), self.edge, self.controlsSlot != nil, self.seekbarSlot != nil, self.controlsWidth);
    [self placeSlot:self.controlsSlot frame:slots.controls];
    [self placeSlot:self.seekbarSlot frame:slots.seekbar];
}

@end

#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
/// A notched band's Liquid Glass (P15): the body and the tab
/// (core/shell/ShellGeometry.h, notchedGlassParts), placed again at every size,
/// as the content view of a glass container, which merges them into one
/// shape with its own inner corners.
API_AVAILABLE(macos(26.0))
@interface JLShellNotchedGlassView : NSView
@property (nonatomic) jl::shell::Notch leading;
@property (nonatomic) jl::shell::Notch trailing;
@property (nonatomic) CGFloat radius;
@property (nonatomic, strong, nullable) NSGlassEffectView* body;
@property (nonatomic, strong, nullable) NSGlassEffectView* tab;
- (void)placeParts;
@end

@implementation JLShellNotchedGlassView

- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed) [self placeParts];
}

/// `frame` (y down from the top) in this view.
- (NSRect)rectFromTop:(const jl::shell::SlotFrame&)frame {
    const CGFloat y = self.isFlipped ? frame.y : NSHeight(self.bounds) - frame.y - frame.height;
    return [self backingAlignedRect:NSMakeRect(frame.x, y, frame.width, frame.height) options:NSAlignAllEdgesNearest];
}

- (void)placeParts {
    const NSRect bounds = self.bounds;
    const jl::shell::GlassParts parts =
        jl::shell::notchedGlassParts(NSWidth(bounds), NSHeight(bounds), _radius, _leading, _trailing);
    _body.frame = [self rectFromTop:parts.body];
    _tab.frame = [self rectFromTop:parts.tab];
    _tab.hidden = parts.tab.width <= 0 || parts.tab.height <= 0;  // a band too small for its notches
}

@end
#endif

#pragma mark - Controller

@implementation JLShellBandViewController {
    jl::shell::BandModel _model;
    NSView* _surfaceView;
    JLShellBandContentView* _contentView;
    __weak JLShellSlotViewController* _controls;
    NSArray<NSLayoutConstraint*>* _placement;
    NSLayoutConstraint* _heightConstraint;  // a band's (not a footer's) height
    NSArray<NSLayoutConstraint*>* _stripAccessoryConstraints;
}

- (instancetype)initWithModel:(const jl::shell::BandModel&)model style:(const jl::shell::BandStyle&)style {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _model = model;
        _style = style;
        _controlsWidth = jl::shell::kControlsWidth;
    }
    return self;
}

- (const jl::shell::BandModel&)model {
    return _model;
}

- (jl::shell::Edge)edge {
    return _model.edge;
}

- (void)loadView {
    self.view = [[JLShellBandView alloc] initWithFrame:NSMakeRect(0, 0, _model.isFooter() ? 320 : 800, _model.height(0, false))];
}

static jl::shell::Notch JLShellBandNotch(NSSize size) {
    return jl::shell::Notch{size.width, size.height};
}

/// The band has a notch (P15).
- (BOOL)isNotched {
    return !JLShellBandNotch(_leadingNotch).empty() || !JLShellBandNotch(_trailingNotch).empty();
}

#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
- (NSGlassEffectView*)makeGlass:(const jl::shell::BandStyle&)style frame:(NSRect)frame API_AVAILABLE(macos(26.0)) {
    NSGlassEffectView* glass = [[NSGlassEffectView alloc] initWithFrame:frame];
    glass.style = style.clear ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
    glass.cornerRadius = style.radius;
    return glass;
}

/// Notched Liquid Glass: the body and the tab in a glass container, which
/// merges glass views closer than its spacing; kNotchGlassMerge radii, so the
/// inner corners come out about as round as the Corners setting (one radius
/// gave about a third of it in the app).
- (NSView*)makeNotchedGlass:(const jl::shell::BandStyle&)style frame:(NSRect)frame API_AVAILABLE(macos(26.0)) {
    NSGlassEffectContainerView* container = [[NSGlassEffectContainerView alloc] initWithFrame:frame];
    container.spacing = style.radius * jl::shell::kNotchGlassMerge;
    JLShellNotchedGlassView* content = [[JLShellNotchedGlassView alloc] initWithFrame:container.bounds];
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    content.leading = JLShellBandNotch(_leadingNotch);
    content.trailing = JLShellBandNotch(_trailingNotch);
    content.radius = style.radius;
    content.body = [self makeGlass:style frame:NSZeroRect];
    content.tab = [self makeGlass:style frame:NSZeroRect];
    [content addSubview:content.body];
    [content addSubview:content.tab];
    [content placeParts];
    container.contentView = content;
    return container;
}
#endif

/// The surface for `style`, filling the band, with the band's notches.
/// Liquid Glass gets no content view: the content is an ordinary sibling
/// above it (NSGlassEffectView.h defines a z-order only for the glass's own
/// content view), so swapping the surface never moves the hosted views.
- (NSView*)makeSurfaceView:(const jl::shell::BandStyle&)style {
    const jl::shell::BandSurface surface = style.surface;
    const NSRect bounds = self.view.bounds;
    NSView* view = nil;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
    if (surface == jl::shell::BandSurface::LiquidGlass) {
        if (@available(macOS 26.0, *)) {
            view = [self isNotched] ? [self makeNotchedGlass:style frame:bounds] : [self makeGlass:style frame:bounds];
        }
    }
#endif
    if (!view && (surface == jl::shell::BandSurface::GlassFill || surface == jl::shell::BandSurface::SolidFill)) {
        JLShellPanelView* fill = [[JLShellPanelView alloc] initWithFrame:bounds];
        jl::shell::EffectiveLook look;
        look.look = surface == jl::shell::BandSurface::SolidFill ? jl::shell::Look::Solid : jl::shell::Look::Glass;
        look.radius = style.radius;
        look.clear = style.clear;
        fill.look = look;
        [fill setLeadingNotch:_leadingNotch trailingNotch:_trailingNotch];
        view = fill;
    }
    if (!view) {
        // Vibrancy, and Liquid Glass on a system without it: 0.2.0's surface.
        NSVisualEffectView* vibrancy = [[NSVisualEffectView alloc] initWithFrame:bounds];
        vibrancy.material = NSVisualEffectMaterialHeaderView;
        vibrancy.blendingMode = NSVisualEffectBlendingModeWithinWindow;
        vibrancy.state = NSVisualEffectStateFollowsWindowActiveState;
        vibrancy.wantsLayer = YES;
        vibrancy.layer.cornerRadius = jl::shell::kRadius;
        vibrancy.layer.masksToBounds = YES;
        view = vibrancy;
    }
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    return view;
}

/// A new surface for the current style and notches, in the old one's place.
- (void)replaceSurface {
    NSView* replacement = [self makeSurfaceView:_style];
    [self.view replaceSubview:_surfaceView with:replacement];  // keeps index 0
    _surfaceView = replacement;
}

- (void)setStyle:(jl::shell::BandStyle)style {
    if (style == _style) return;
    _style = style;
    if (!self.isViewLoaded || !_surfaceView) return;
    [self replaceSurface];  // with the notches (P15 R3)
    JLShellLog(jl::ns(_model.surfaceText(style)));
}

- (void)setLeadingNotch:(NSSize)leading trailingNotch:(NSSize)trailing {
    if (NSEqualSizes(leading, _leadingNotch) && NSEqualSizes(trailing, _trailingNotch)) return;
    _leadingNotch = leading;
    _trailingNotch = trailing;
    if (!self.isViewLoaded || !_surfaceView) return;
    if ([_surfaceView isKindOfClass:[JLShellPanelView class]]) {
        [(JLShellPanelView*)_surfaceView setLeadingNotch:leading trailingNotch:trailing];
    } else if (_style.surface == jl::shell::BandSurface::LiquidGlass) {
        [self replaceSurface];  // one glass view, or the notched pair
        JLShellLog(jl::ns(_model.notchedText(_style, [self isNotched])));
    }
}

- (nullable JLShellSlotViewController*)addSlotForElement:(const std::string&)element toContent:(NSView*)content {
    if (element.empty()) return nil;
    JLShellSlotViewController* slot =
        [[JLShellSlotViewController alloc] initWithElementName:jl::ns(element) slot:@(jl::shell::slotFor(_model.edge))];
    [self addChildViewController:slot];
    NSView* view = slot.view;
    view.autoresizingMask = NSViewNotSizable;  // placed by frame in -layout
    [content addSubview:view];
    return slot;
}

- (NSViewController*)hostedControls {
    return _controls.hostedController;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSView* band = self.view;

    _surfaceView = [self makeSurfaceView:_style];
    [band addSubview:_surfaceView];  // subview 0

    // A footer clips: its slot may be wider than a narrow column allows.
    if (_model.isFooter()) band.clipsToBounds = YES;

    JLShellBandContentView* content = [[JLShellBandContentView alloc] initWithFrame:band.bounds];
    content.edge = _model.edge;
    content.footer = _model.isFooter();
    content.dragsWindow = _dragsWindow;
    content.controlsWidth = _controlsWidth;
    _contentView = content;
    content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [band addSubview:content];  // subview 1, above the surface

    _controls = [self addSlotForElement:_model.controls toContent:content];
    content.controlsSlot = _controls.view;
    content.seekbarSlot = [self addSlotForElement:_model.seekbar toContent:content].view;
    content.seekbarSlot.hidden = _idleWaveform;
    content.idleWaveform = _idleWaveform;

    JLShellLog(jl::ns(_model.placedText(_style)));
}

- (void)placeInView:(NSView*)root {
    NSView* band = self.view;
    band.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:band];

    if (_model.isFooter()) {
        NSArray<NSLayoutConstraint*>* constraints = @[
            [band.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
            [band.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
            [band.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
            [band.heightAnchor constraintEqualToConstant:jl::shell::kColumnFooterHeight],
        ];
        for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
        [NSLayoutConstraint activateConstraints:constraints];
        _placement = constraints;
        return;
    }

    _heightConstraint = [band.heightAnchor constraintEqualToConstant:[self bandHeightNow]];
    NSMutableArray<NSLayoutConstraint*>* constraints = [NSMutableArray arrayWithArray:@[
        [band.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:jl::shell::kGap],
        [band.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-jl::shell::kGap],
        _heightConstraint,
    ]];
    if (_model.edge != jl::shell::Edge::Top) {
        [constraints addObject:[band.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-jl::shell::kGap]];
    }
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    if (_model.edge == jl::shell::Edge::Top) [constraints addObjectsFromArray:JLShellTopOffsetConstraints(band, root)];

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

- (CGFloat)bandHeightNow {
    return _model.height(_compactStrip, _idleWaveform);
}

- (void)setIdleWaveform:(BOOL)idle {
    idle = _model.idle(idle);
    if (idle == _idleWaveform) return;
    _idleWaveform = idle;
    _contentView.seekbarSlot.hidden = idle;
    _contentView.idleWaveform = idle;
    _contentView.needsDisplay = YES;
    _heightConstraint.constant = [self bandHeightNow];
}

- (void)setCompactStrip:(CGFloat)compactStrip {
    const CGFloat strip = _model.strip(compactStrip);
    if (strip == _compactStrip) return;
    _compactStrip = strip;
    _heightConstraint.constant = [self bandHeightNow];
}

- (void)setControlsWidth:(CGFloat)controlsWidth {
    if (controlsWidth == _controlsWidth) return;
    _controlsWidth = controlsWidth;
    _contentView.controlsWidth = controlsWidth;
    _contentView.needsLayout = YES;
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
                                                                           constant:-jl::shell::kGap];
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
