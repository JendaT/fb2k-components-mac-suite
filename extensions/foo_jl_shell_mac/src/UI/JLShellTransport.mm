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

#include "shell/ShellGeometry.h"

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
@property (nonatomic) BOOL footer;  // the controls alone in columnFooterSlot
@property (nonatomic) BOOL dragsWindow;  // Compact: empty space drags the window
@property (nonatomic, weak, nullable) NSView* controlsSlot;
@property (nonatomic, weak, nullable) NSView* seekbarSlot;
@end

@implementation JLShellBandContentView

- (void)drawRect:(NSRect)dirtyRect {
    if (!self.idleWaveform) return;
    const CGFloat mid = NSMidX(self.bounds);
    if (mid < 136) return;
    const CGFloat y = NSMidY(self.bounds);
    NSColor* tint = NSColor.secondaryLabelColor;
    NSDictionary* attrs = @{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName: tint};
    NSString* label = @"No waveform";
    const NSSize size = [label sizeWithAttributes:attrs];
    const CGFloat start = floor(mid - (size.width + 21) / 2);
    JLShellDrawSymbol(@"waveform", NSMakeRect(start, y - 7, 14, 14), tint);
    [label drawAtPoint:NSMakePoint(start + 21, floor(y - size.height / 2)) withAttributes:attrs];
    if (start > 130) {
        [NSColor.separatorColor setFill];
        const CGFloat pixel = 1 / MAX(self.window.backingScaleFactor, 1);
        for (CGFloat x : {100.0, 2 * mid - start + 12}) {
            NSRectFillUsingOperation(NSMakeRect(x, floor(y), start - 112, pixel), NSCompositingOperationSourceOver);
        }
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
        jl::shell::bandSlots(NSWidth(self.bounds), self.edge, self.controlsSlot != nil, self.seekbarSlot != nil);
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
    NSString* _controls;
    NSString* _seekbar;
    jl::shell::Column _column;  // a footer's column
    NSView* _surfaceView;
    JLShellBandContentView* _contentView;
    NSArray<NSLayoutConstraint*>* _placement;
    NSLayoutConstraint* _heightConstraint;  // a band's (not a footer's) height
    NSArray<NSLayoutConstraint*>* _stripAccessoryConstraints;
}

- (instancetype)initWithControls:(NSString*)controls
                         seekbar:(NSString*)seekbar
                            edge:(jl::shell::Edge)edge
                           style:(const jl::shell::BandStyle&)style {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _controls = [controls copy];
        _seekbar = [seekbar copy];
        _edge = edge;
        _style = style;
    }
    return self;
}

- (instancetype)initFooterWithControls:(NSString*)controls
                                column:(jl::shell::Column)column
                                 style:(const jl::shell::BandStyle&)style {
    if ((self = [self initWithControls:controls seekbar:nil edge:jl::shell::Edge::Bottom style:style])) {
        _footer = YES;
        _column = column;
    }
    return self;
}

- (void)loadView {
    const CGFloat height = _footer ? jl::shell::kColumnFooterHeight : jl::shell::bandHeight(_edge);
    self.view = [[JLShellBandView alloc] initWithFrame:NSMakeRect(0, 0, _footer ? 320 : 800, height)];
}

- (NSString*)edgeName {
    if (_footer) return [NSString stringWithFormat:@"%s footer", jl::shell::columnName(_column)];
    return _edge == jl::shell::Edge::Top ? @"top band" : @"bottom bar";
}

- (BOOL)holdsControls:(NSString*)controls seekbar:(NSString*)seekbar {
    return [(_controls ?: @"") isEqualToString:controls ?: @""] && [(_seekbar ?: @"") isEqualToString:seekbar ?: @""];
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

/// For log lines: "liquid glass", "liquid glass, clear, radius 18".
static NSString* JLShellBandStyleText(const jl::shell::BandStyle& style) {
    NSMutableString* text = [NSMutableString stringWithUTF8String:jl::shell::surfaceName(style.surface)];
    if (style.clear) [text appendString:@", clear"];
    if (style.radius != jl::shell::kRadius) [text appendFormat:@", radius %.0f", style.radius];
    return text;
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
    JLShellLog([NSString stringWithFormat:@"band: %@ surface %@", [self edgeName], JLShellBandStyleText(style)]);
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
        JLShellLog([NSString stringWithFormat:@"band: %@ surface %@, %@", [self edgeName], JLShellBandStyleText(_style),
                    [self isNotched] ? @"notched (two glass views merged)" : @"not notched"]);
    }
}

- (nullable NSView*)addSlotForElement:(NSString*)element toContent:(NSView*)content {
    if (element.length == 0) return nil;
    JLShellSlotViewController* slot =
        [[JLShellSlotViewController alloc] initWithElementName:element slot:@(jl::shell::slotFor(_edge))];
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
    content.seekbarSlot.hidden = _idleWaveform;
    content.idleWaveform = _idleWaveform;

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
    if (_edge != jl::shell::Edge::Top) {
        [constraints addObject:[band.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-jl::shell::kGap]];
    }
    for (NSLayoutConstraint* constraint in constraints) constraint.priority = 999;
    if (_edge == jl::shell::Edge::Top) [constraints addObjectsFromArray:JLShellTopOffsetConstraints(band, root)];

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
    return _edge == jl::shell::Edge::Top ? jl::shell::bandHeight(_edge, _compactStrip, _idleWaveform) : jl::shell::bandHeight(_edge);
}

- (void)setIdleWaveform:(BOOL)idle {
    idle = idle && _edge == jl::shell::Edge::Top && _seekbar.length && !_controls.length;
    if (idle == _idleWaveform) return;
    _idleWaveform = idle;
    _contentView.seekbarSlot.hidden = idle;
    _contentView.idleWaveform = idle;
    _contentView.needsDisplay = YES;
    _heightConstraint.constant = [self bandHeightNow];
}

- (void)setCompactStrip:(CGFloat)compactStrip {
    const CGFloat strip = (_edge == jl::shell::Edge::Top && !_footer) ? MAX(0, compactStrip) : 0;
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
