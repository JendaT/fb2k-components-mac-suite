//
//  ScrobbleWidgetView.mm
//  foo_jl_scrobble_mac
//
//  Custom NSView for displaying Last.fm stats widget
//

#import "ScrobbleWidgetView.h"
#import "../Core/TopAlbum.h"
#import "../Core/RecentTrack.h"
#import <QuartzCore/QuartzCore.h>

#import "../Core/CoreBridge.h"

#include "Services.h"
#include "scrobble/WidgetViewModel.h"

using namespace jl::scrobble;

#pragma mark - Painting

// The system's greys have a colour space of their own; the same number in sRGB
// comes out a little different.
static NSColor *PaintColor(const jl::Paint &paint) {
    const jl::Colour *own = std::get_if<jl::Colour>(&paint.source);
    if (own && own->value.r == own->value.g && own->value.g == own->value.b) {
        return [NSColor colorWithWhite:own->value.r alpha:own->value.a * paint.alpha];
    }
    return jl::colour(paint, nil);
}

static NSBezierPath *BezierPath(const jl::Shape &shape) {
    using Kind = jl::Shape::Kind;
    const NSRect rect = jl::cg(shape.rect);
    switch (shape.kind) {
        case Kind::Rect: return [NSBezierPath bezierPathWithRect:rect];
        case Kind::Rounded: return [NSBezierPath bezierPathWithRoundedRect:rect xRadius:shape.radius yRadius:shape.radius];
        case Kind::Ellipse: return [NSBezierPath bezierPathWithOvalInRect:rect];
        case Kind::Path: break;
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    for (const jl::PathSegment &s : shape.path) {
        switch (s.kind) {
            case jl::PathSegment::Kind::Move: [path moveToPoint:jl::cg(s.a)]; break;
            case jl::PathSegment::Kind::Line: [path lineToPoint:jl::cg(s.a)]; break;
            case jl::PathSegment::Kind::Cubic: [path curveToPoint:jl::cg(s.c) controlPoint1:jl::cg(s.a) controlPoint2:jl::cg(s.b)]; break;
            case jl::PathSegment::Kind::Close: [path closePath]; break;
        }
    }
    return path;
}

namespace {

// Each step of the plan. The view's pictures are the only thing it needs from outside.
struct Painter {
    NSImage *profilePicture;
    NSImage *(^pictureAt)(const std::string &url);

    void operator()(const Plan::Clip &clip) const {
        [NSGraphicsContext saveGraphicsState];
        [BezierPath(clip.shape) addClip];
    }
    void operator()(const Plan::EndClip &) const { [NSGraphicsContext restoreGraphicsState]; }

    void operator()(const Plan::Fill &fill) const {
        [NSGraphicsContext saveGraphicsState];
        if (fill.shadow) {
            NSShadow *shadow = [[NSShadow alloc] init];
            shadow.shadowColor = PaintColor({fill.shadow->colour});
            shadow.shadowOffset = NSMakeSize(fill.shadow->dx, fill.shadow->dy);
            shadow.shadowBlurRadius = fill.shadow->blur;
            [shadow set];
        }
        [PaintColor(fill.paint) setFill];
        if (fill.shape.kind == jl::Shape::Kind::Rect) {
            NSRectFillUsingOperation(jl::cg(fill.shape.rect), fill.replaces ? NSCompositingOperationCopy : NSCompositingOperationSourceOver);
        } else {
            [BezierPath(fill.shape) fill];
        }
        [NSGraphicsContext restoreGraphicsState];
    }

    void operator()(const Plan::Line &line) const {
        NSBezierPath *path = BezierPath(line.shape);
        path.lineWidth = line.stroke.width;
        if (line.stroke.cap == jl::Stroke::Cap::Round) {
            path.lineCapStyle = NSLineCapStyleRound;
            path.lineJoinStyle = NSLineJoinStyleRound;
        }
        [PaintColor(line.paint) setStroke];
        [path stroke];
    }

    void operator()(const Plan::Text &text) const {
        NSMutableDictionary *attributes = [@{NSFontAttributeName: jl::font(text.font),
                                             NSForegroundColorAttributeName: PaintColor(text.paint)} mutableCopy];
        if (text.centred || text.fit == Plan::Text::Fit::Cut) {
            NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
            if (text.centred) style.alignment = NSTextAlignmentCenter;
            style.lineBreakMode = text.fit == Plan::Text::Fit::Cut ? NSLineBreakByTruncatingTail : NSLineBreakByWordWrapping;
            attributes[NSParagraphStyleAttributeName] = style;
        }
        NSString *string = jl::ns(text.text);
        const NSRect box = jl::cg(text.box);
        if (text.fit == Plan::Text::Fit::Free) {
            [string drawAtPoint:box.origin withAttributes:attributes];
        } else {
            [string drawInRect:box withAttributes:attributes];
        }
    }

    void operator()(const Plan::Picture &picture) const {
        NSImage *image = pictureAt(picture.url);
        if (!picture.part) {
            drawWhole(image, picture.box);
            return;
        }
        [image drawInRect:jl::cg(picture.box)
                 fromRect:jl::cg(*picture.part)
                operation:NSCompositingOperationSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
    }
    void operator()(const Plan::ProfilePicture &picture) const { drawWhole(profilePicture, picture.box); }
    static void drawWhole(NSImage *image, const jl::Rect &box) {
        [image drawInRect:jl::cg(box) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
    }

    // The palette's colours go to the symbol's layers in order
    void operator()(const Plan::Symbol &symbol) const {
        if (symbol.box.empty()) return;
        NSString *name = symbol.kind == Plan::Symbol::Kind::Reload    ? @"arrow.clockwise"
                         : symbol.kind == Plan::Symbol::Kind::Slideshow ? @"play.rectangle"
                                                                        : @"play.rectangle.fill";
        NSMutableArray<NSColor *> *colors = [NSMutableArray array];
        for (const jl::Paint &paint : symbol.layers) [colors addObject:PaintColor(paint)];
        NSImageSymbolConfiguration *config =
            [NSImageSymbolConfiguration configurationWithPointSize:Plan::kSymbolSize weight:NSFontWeightMedium];
        config = [config configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:colors]];
        NSImage *image = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:@(symbol.spokenName)] imageWithSymbolConfiguration:config];
        if (!image) return;

        const NSSize size = image.size;
        const jl::Point middle = symbol.box.centre();
        [image drawInRect:NSMakeRect(round(middle.x - size.width / 2), round(middle.y - size.height / 2), size.width, size.height)
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:nil];
    }

    void operator()(const Plan::Shade &shade) const {
        const jl::Gradient &g = shade.gradient;
        NSMutableArray<NSColor *> *colors = [NSMutableArray array];
        std::vector<CGFloat> locations;
        for (const auto &[location, colour] : g.stops) {
            [colors addObject:PaintColor({colour})];
            locations.push_back(location);
        }
        NSGradient *gradient = [[NSGradient alloc] initWithColors:colors atLocations:locations.data() colorSpace:colors.firstObject.colorSpace];
        [gradient drawFromCenter:jl::cg(g.from) radius:0 toCenter:jl::cg(g.to) radius:g.radius options:0];
    }
};

} // namespace

#pragma mark -

@interface ScrobbleWidgetView ()
@property (nonatomic, strong) NSTrackingArea *trackingArea;
@property (nonatomic, assign) CGFloat arrowOpacity;
// Glass effect
@property (nonatomic, strong, nullable) NSVisualEffectView *glassEffectView;
// Draws the widget content (see ScrobbleWidgetCanvasView)
@property (nonatomic, strong) NSView *canvasView;
- (void)drawCanvasRect:(NSRect)dirtyRect;
@end

// Draws the widget's content on behalf of ScrobbleWidgetView. A view's own
// drawRect: output always renders below its subviews, so the glass background
// subview used to cover everything the widget drew; drawing in a subview lets
// the glass sit underneath it.
@interface ScrobbleWidgetCanvasView : NSView
@property (nonatomic, weak) ScrobbleWidgetView *owner;
@end

@implementation ScrobbleWidgetCanvasView

- (BOOL)isFlipped {
    return YES;
}

// Mouse handling (tracking area, menus, scrolling) stays on the widget view
- (NSView *)hitTest:(NSPoint)point {
    return nil;
}

- (void)drawRect:(NSRect)dirtyRect {
    [self.owner drawCanvasRect:dirtyRect];
}

@end

@implementation ScrobbleWidgetView {
    std::unique_ptr<WidgetViewModel> _model;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        static const std::shared_ptr<jl::LocalCalendar> timeOfDay =
            jl::makeCalendar({.date = jl::DateStyle::None, .time = jl::DateStyle::Short});
        _model = std::make_unique<WidgetViewModel>(jl::makeTextMeasurer(), jl::makeClock(), timeOfDay);
        self.wantsLayer = YES;

        ScrobbleWidgetCanvasView *canvas = [[ScrobbleWidgetCanvasView alloc] initWithFrame:self.bounds];
        canvas.owner = self;
        canvas.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:canvas];
        _canvasView = canvas;

        // Use minimum priorities so the view doesn't resist being resized by the layout system
        [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
        [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

        [self setupTrackingArea];
    }
    return self;
}

// Don't constrain intrinsic size - let layout system decide
- (NSSize)intrinsicContentSize {
    // Intentionally returns no intrinsic size - let layout system decide
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

// Override fittingSize to not constrain layout
- (NSSize)fittingSize {
    // Return current bounds - let layout system control sizing
    return self.bounds.size;
}

- (void)dealloc {
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }
}

#pragma mark - What Is Shown

- (ScrobbleWidgetState)state { return (ScrobbleWidgetState)_model->info.state; }
- (void)setState:(ScrobbleWidgetState)state { _model->info.state = (WidgetState)state; }
- (NSString *)errorMessage { return _model->info.message ? jl::ns(*_model->info.message) : nil; }
- (void)setErrorMessage:(NSString *)message { _model->info.message = jl::optStr(message); }
- (BOOL)isRefreshing { return _model->info.refreshing; }
- (void)setIsRefreshing:(BOOL)refreshing { _model->info.refreshing = refreshing; }

- (NSString *)username { return _model->info.username.empty() ? nil : jl::ns(_model->info.username); }
- (void)setUsername:(NSString *)username { _model->info.username = jl::str(username); }
- (void)setProfileImage:(NSImage *)image {
    _profileImage = image;
    _model->info.hasProfilePicture = image != nil;
}

- (ScrobbleWidgetViewMode)viewMode { return (ScrobbleWidgetViewMode)_model->mode(); }
- (void)setViewMode:(ScrobbleWidgetViewMode)mode { _model->setMode((WidgetMode)mode); }
- (ScrobbleChartPeriod)currentPeriod { return (ScrobbleChartPeriod)_model->period(); }
- (void)setCurrentPeriod:(ScrobbleChartPeriod)period { _model->setPeriod((ChartPeriod)period); }
- (ScrobbleChartType)currentType { return (ScrobbleChartType)_model->kind(); }
- (void)setCurrentType:(ScrobbleChartType)type { _model->setKind((ChartKind)type); }
- (NSInteger)recentTrackCount { return _model->info.trackCount; }
- (void)setRecentTrackCount:(NSInteger)count { _model->info.trackCount = count; }

- (void)setTopAlbums:(NSArray<TopAlbum *> *)topAlbums {
    _topAlbums = [topAlbums copy];
    std::vector<ChartItem> items;
    for (TopAlbum *album in _topAlbums) items.push_back(album.item);
    _model->setChart(std::move(items));
}
- (void)setRecentTracks:(NSArray<RecentTrack *> *)recentTracks {
    _recentTracks = [recentTracks copy];
    std::vector<RecentPlay> plays;
    for (RecentTrack *track in _recentTracks) plays.push_back(track.play);
    _model->setRecentPlays(std::move(plays));
}

- (NSInteger)scrobbledToday { return _model->info.scrobbledToday; }
- (void)setScrobbledToday:(NSInteger)count { _model->info.scrobbledToday = count; }
- (NSInteger)queueCount { return _model->info.queued; }
- (void)setQueueCount:(NSInteger)count { _model->info.queued = count; }
- (NSDate *)lastUpdated { return ScrobbleDate(_model->info.updated); }
- (void)setLastUpdated:(NSDate *)date { _model->info.updated = ScrobbleWallTime(date); }

- (BOOL)streakEnabled { return _model->info.streakEnabled; }
- (void)setStreakEnabled:(BOOL)enabled { _model->info.streakEnabled = enabled; }
- (NSInteger)streakDays { return _model->info.streakDays; }
- (void)setStreakDays:(NSInteger)days { _model->info.streakDays = days; }
- (BOOL)streakNeedsContinuation { return _model->info.streakNeedsContinuation; }
- (void)setStreakNeedsContinuation:(BOOL)needs { _model->info.streakNeedsContinuation = needs; }
- (BOOL)streakDiscoveryInProgress { return _model->info.streakDiscoveryInProgress; }
- (void)setStreakDiscoveryInProgress:(BOOL)inProgress { _model->info.streakDiscoveryInProgress = inProgress; }

- (BOOL)slideshowActive { return _model->info.slideshowActive; }
- (void)setSlideshowActive:(BOOL)active { _model->info.slideshowActive = active; }
- (NSInteger)slideshowInterval { return _model->info.slideshowInterval; }
- (void)setSlideshowInterval:(NSInteger)seconds { _model->info.slideshowInterval = seconds; }
- (NSInteger)slideshowScreens { return _model->info.slideshowScreens; }
- (void)setSlideshowScreens:(NSInteger)screens { _model->info.slideshowScreens = (int)screens; }

- (CGFloat)arrowOpacity { return _model->arrowOpacity; }
- (void)setArrowOpacity:(CGFloat)opacity { _model->arrowOpacity = opacity; }

#pragma mark - Background Settings

- (void)setUseGlassBackground:(BOOL)useGlassBackground {
    if (_useGlassBackground == useGlassBackground) return;
    _useGlassBackground = useGlassBackground;

    if (useGlassBackground) {
        if (!_glassEffectView) {
            _glassEffectView = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
            _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            _glassEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
            _glassEffectView.material = NSVisualEffectMaterialSidebar;
            _glassEffectView.state = NSVisualEffectStateActive;
        }
        [self addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:_canvasView];
    } else {
        [_glassEffectView removeFromSuperview];
    }
    [self setNeedsDisplay:YES];
}

#pragma mark - Tracking Area

- (void)setupTrackingArea {
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }

    NSTrackingAreaOptions options = (NSTrackingMouseEnteredAndExited |
                                     NSTrackingMouseMoved |
                                     NSTrackingActiveAlways |
                                     NSTrackingInVisibleRect);

    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:options
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];

    NSLog(@"[ScrobbleWidget] setupTrackingArea - bounds: %@, window: %@",
          NSStringFromRect(self.bounds), self.window ? @"YES" : @"NO");
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    [self setupTrackingArea];
}

#pragma mark - View Sizing

- (void)setFrameSize:(NSSize)newSize {
    NSSize oldSize = self.frame.size;
    [super setFrameSize:newSize];
    if (!NSEqualSizes(oldSize, newSize)) {
        NSLog(@"[ScrobbleWidget] setFrameSize: %@ -> %@", NSStringFromSize(oldSize), NSStringFromSize(newSize));
        [self setNeedsDisplay:YES];
    }
}

- (void)setBounds:(NSRect)bounds {
    NSRect oldBounds = self.bounds;
    [super setBounds:bounds];
    if (!NSEqualRects(oldBounds, bounds)) {
        NSLog(@"[ScrobbleWidget] setBounds: %@ -> %@", NSStringFromRect(oldBounds), NSStringFromRect(bounds));
        [self setNeedsDisplay:YES];
    }
}

- (void)setFrame:(NSRect)frame {
    NSRect oldFrame = self.frame;
    [super setFrame:frame];
    if (!NSEqualRects(oldFrame, frame)) {
        NSLog(@"[ScrobbleWidget] setFrame: %@ -> %@", NSStringFromRect(oldFrame), NSStringFromRect(frame));
        [self setNeedsDisplay:YES];
    }
}

- (void)layout {
    [super layout];
    [self setNeedsDisplay:YES];
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    [super resizeSubviewsWithOldSize:oldSize];
    [self setNeedsDisplay:YES];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        NSLog(@"[ScrobbleWidget] viewDidMoveToWindow - bounds: %@", NSStringFromRect(self.bounds));
        [self setupTrackingArea];
        [self setNeedsDisplay:YES];
    }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

#pragma mark - Mouse Events

- (jl::Point)pointOfEvent:(NSEvent *)event {
    return jl::point([self convertPoint:event.locationInWindow fromView:nil]);
}

- (void)mouseEntered:(NSEvent *)event {
    _model->enter();
    [self animateArrowOpacity:1.0];
}

- (void)mouseExited:(NSEvent *)event {
    _model->leave();
    [self animateArrowOpacity:0.0];
    [self setNeedsDisplay:YES];
}

- (void)mouseMoved:(NSEvent *)event {
    if (_model->hover([self pointOfEvent:event])) [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (const auto action = _model->press([self pointOfEvent:event])) [self perform:*action];
}

- (void)rightMouseDown:(NSEvent *)event {
    [self perform:_model->secondaryPress([self pointOfEvent:event])];
}

- (void)scrollWheel:(NSEvent *)event {
    const jl::WheelInput by{.dy = event.scrollingDeltaY, .precise = (bool)event.hasPreciseScrollingDeltas};
    switch (_model->wheel([self pointOfEvent:event], by)) {
        case WidgetViewModel::Wheel::Taken: break;
        case WidgetViewModel::Wheel::Redraw: [self setNeedsDisplay:YES]; break;
        case WidgetViewModel::Wheel::PassOn: [super scrollWheel:event]; break;
    }
}

- (void)showMenu:(WidgetMenu)which at:(jl::Point)corner {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(_model->menuItems(which), [weakSelf, which](int item) { [weakSelf perform:actionFor(which, item)]; });
    [menu popUpMenuPositioningItem:nil atLocation:jl::cg(corner) inView:self];
}

- (void)perform:(const WidgetAction &)action {
    using Do = WidgetAction::Do;
    const id<ScrobbleWidgetViewDelegate> delegate = _delegate;
    const NSInteger value = action.value;
    switch (action.what) {
        case Do::OpenProfile: [delegate widgetViewOpenLastFmProfile:self]; break;
        case Do::Refresh: [delegate widgetViewRequestsRefresh:self]; break;
        case Do::ToggleSlideshow: [delegate widgetViewToggleSlideshow:self]; break;
        case Do::PreviousMode: [delegate widgetViewNavigatePreviousViewMode:self]; break;
        case Do::NextMode: [delegate widgetViewNavigateNextViewMode:self]; break;
        case Do::OpenAlbum: [delegate widgetView:self didClickAlbumAtIndex:value]; break;
        case Do::OpenTrack: [delegate widgetView:self didClickRecentTrackAtIndex:value]; break;
        case Do::ShowMenu: [self showMenu:action.menu at:action.at]; break;
        case Do::ShowContextMenu: [delegate widgetViewRequestsContextMenu:self atPoint:jl::cg(action.at)]; break;
        case Do::SelectMode: [delegate widgetView:self didSelectViewMode:(ScrobbleWidgetViewMode)value]; break;
        case Do::SelectPeriod: [delegate widgetView:self didSelectPeriod:(ScrobbleChartPeriod)value]; break;
        case Do::SelectKind: [delegate widgetView:self didSelectType:(ScrobbleChartType)value]; break;
        case Do::SelectTrackCount: [delegate widgetView:self didSelectTrackCount:value]; break;
        case Do::SelectInterval: [delegate widgetView:self didSelectSlideshowInterval:value]; break;
        case Do::ToggleScreen: [delegate widgetView:self didToggleSlideshowScreen:value]; break;
    }
}

#pragma mark - Animation

- (void)animateArrowOpacity:(CGFloat)targetOpacity {
    CGFloat startOpacity = self.arrowOpacity;
    NSTimeInterval startTime = [NSDate timeIntervalSinceReferenceDate];

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.0/60.0 repeats:YES block:^(NSTimer *t) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                [t invalidate];
                return;
            }

            NSTimeInterval elapsed = [NSDate timeIntervalSinceReferenceDate] - startTime;
            strongSelf.arrowOpacity = fadedArrows(startOpacity, targetOpacity, elapsed);
            [strongSelf setNeedsDisplay:YES];

            if (elapsed >= kArrowFadeSeconds) {
                [t invalidate];
            }
        }];
        [[NSRunLoop currentRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}

#pragma mark - Drawing

- (BOOL)isFlipped {
    return YES;  // Use top-left origin for easier layout
}

// The canvas subview does the drawing; forward every redraw request (from
// this view and from the controller) to it
- (void)setNeedsDisplay:(BOOL)needsDisplay {
    [super setNeedsDisplay:needsDisplay];
    [_canvasView setNeedsDisplay:needsDisplay];
}

- (void)setNeedsDisplayInRect:(NSRect)rect {
    [super setNeedsDisplayInRect:rect];
    [_canvasView setNeedsDisplayInRect:rect];
}

- (NSImage *)pictureAt:(const std::string &)url {
    NSURL *key = _albumImages ? ScrobbleURL(url) : nil;
    return key ? _albumImages[key] : nil;
}

// The controller finds the pictures of artists and tracks after it has set the
// chart, and writes them into its items
- (void)updatePictureURLs {
    for (NSUInteger i = 0; i < _topAlbums.count; ++i) _model->setPictureUrl(i, jl::str(_topAlbums[i].imageURL.absoluteString));
}

// Called from the canvas's drawRect:; its bounds match this view's
- (void)drawCanvasRect:(NSRect)dirtyRect {
    // Log first draw to help diagnose sizing issues
    static BOOL firstDraw = YES;
    if (firstDraw) {
        NSLog(@"[ScrobbleWidget] FIRST drawRect - bounds: %@, state: %ld",
              NSStringFromRect(self.bounds), (long)self.state);
        firstDraw = NO;
    }

    // Background (skip if using glass effect - it handles its own background)
    if (!_useGlassBackground) {
        NSColor *bgColor = _backgroundColor ?: [NSColor windowBackgroundColor];
        [bgColor setFill];
        NSRectFill(dirtyRect);
    }

    [self updatePictureURLs];
    const WidgetPlan plan = _model->draw(jl::size(self.bounds.size), [self](const std::string &url) -> std::optional<jl::Size> {
        NSImage *image = [self pictureAt:url];
        return image ? std::optional(jl::size(image.size)) : std::nullopt;
    });
    const Painter painter{_profileImage, ^(const std::string &url) { return [self pictureAt:url]; }};
    for (const Plan::Step &step : plan) std::visit(painter, step);
}

#pragma mark - Public Methods

- (ScrobbleDisplayStyle)displayStyle { return (ScrobbleDisplayStyle)_model->style(); }
- (void)setDisplayStyle:(ScrobbleDisplayStyle)style { _model->setStyle((DisplayStyle)style, {}, false); }

- (void)setDisplayStyle:(ScrobbleDisplayStyle)style animated:(BOOL)animated {
    if (self.displayStyle == style) return;

    [self updatePictureURLs];
    const std::vector<TileMove> moves = _model->setStyle((DisplayStyle)style, jl::size(self.bounds.size), animated && self.window);
    [self setNeedsDisplay:YES];  // redraw chrome under the animating layers
    if (moves.empty()) return;

    CAMediaTimingFunction *timing = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    NSMutableArray<CALayer *> *animLayers = [NSMutableArray array];

    for (const TileMove &move : moves) {
        CALayer *itemLayer = [CALayer layer];
        itemLayer.frame = jl::cg(move.from);
        if (NSImage *itemImage = [self pictureAt:move.url]) {
            itemLayer.contents = itemImage;
            itemLayer.contentsGravity = kCAGravityResizeAspectFill;
        } else {
            itemLayer.backgroundColor = [NSColor tertiaryLabelColor].CGColor;
        }
        itemLayer.masksToBounds = YES;
        itemLayer.cornerRadius = move.fromRadius;

        [self.layer addSublayer:itemLayer];
        [animLayers addObject:itemLayer];

        CABasicAnimation *(^change)(NSString *, id, id) = ^(NSString *key, id from, id to) {
            CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:key];
            animation.fromValue = from;
            animation.toValue = to;
            animation.duration = kStyleChangeSeconds;
            animation.timingFunction = timing;
            return animation;
        };
        CAAnimationGroup *group = [CAAnimationGroup animation];
        group.animations = @[
            change(@"bounds", [NSValue valueWithRect:NSMakeRect(0, 0, move.from.w, move.from.h)], [NSValue valueWithRect:NSMakeRect(0, 0, move.to.w, move.to.h)]),
            change(@"position", [NSValue valueWithPoint:jl::cg(move.from.centre())], [NSValue valueWithPoint:jl::cg(move.to.centre())]),
            change(@"cornerRadius", @(move.fromRadius), @(move.toRadius)),
        ];
        group.duration = kStyleChangeSeconds;
        group.fillMode = kCAFillModeForwards;
        group.removedOnCompletion = NO;

        [itemLayer addAnimation:group forKey:@"transition"];

        // Set final values
        itemLayer.frame = jl::cg(move.to);
        itemLayer.cornerRadius = move.toRadius;
    }

    // Remove overlay layers after animation completes
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStyleChangeSeconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        for (CALayer *layer in animLayers) {
            [layer removeFromSuperlayer];
        }
        self->_model->styleChangeEnded();
        [self setNeedsDisplay:YES];
    });
}

- (void)refreshDisplay {
    [self setNeedsDisplay:YES];
    // Force immediate redraw - foobar2000's view hierarchy may not
    // propagate setNeedsDisplay from embedded widget views.
    [self displayIfNeeded];
}

@end
