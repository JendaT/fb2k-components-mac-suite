//
//  WidgetViewTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/widget_view.txt with the real view: its events,
//  its menus and what it hands to AppKit while it draws.
//

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

#import "../src/Core/CoreBridge.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/TopAlbum.h"
#import "../src/UI/ScrobbleWidgetView.h"

#include "../../../core/scrobble/tests/WidgetScript.h"

using widget::shown;

#pragma mark - What AppKit is asked to draw

static std::vector<std::string> *drawing = nullptr;     // while the view draws
static int depth = 0;                                   // AppKit calls these methods itself, too
static std::string fillColour, strokeColour;

static std::string shownColour(NSColor *c) {
    if (c.type == NSColorTypeCatalog) {
        static NSDictionary<NSString *, NSString *> *const names = @{
            @"labelColor": @"text", @"secondaryLabelColor": @"secondary", @"tertiaryLabelColor": @"tertiary", @"controlAccentColor": @"accent",
            @"separatorColor": @"separator", @"systemRedColor": @"red", @"systemOrangeColor": @"orange", @"windowBackgroundColor": @"window"};
        return jl::str(names[c.colorNameComponent] ?: c.colorNameComponent);
    }
    NSColor *grey = [c colorUsingColorSpace:NSColorSpace.genericGamma22GrayColorSpace];
    return widget::grey(grey.whiteComponent, grey.alphaComponent);
}

static void drew(const std::string &line) {
    if (drawing && depth == 1) drawing->push_back(line);
}

/// Puts `make(original)` in place of a method
template <class Function, class Make> static void replace(Class c, SEL s, Make make) {
    Method m = class_getInstanceMethod(c, s);
    Function original = reinterpret_cast<Function>(method_getImplementation(m));
    const IMP mine = imp_implementationWithBlock(make(original));
    if (!class_addMethod(c, s, mine, method_getTypeEncoding(m))) method_setImplementation(m, mine);
}

struct Deeper {
    Deeper() { ++depth; }
    ~Deeper() { --depth; }
};

static void watchColour(SEL s, std::string &current) {
    using Set = void (*)(id, SEL);
    std::string *const now = &current;
    unsigned count = 0;
    Class *const classes = objc_copyClassList(&count);
    for (unsigned n = 0; n < count; ++n) {
        const Class c = classes[n];
        bool isColour = false;
        for (Class up = c; up; up = class_getSuperclass(up)) isColour |= up == NSColor.class;
        if (!isColour) continue;
        unsigned own = 0;
        Method *methods = class_copyMethodList(c, &own);
        bool has = false;
        for (unsigned i = 0; i < own; ++i) has |= method_getName(methods[i]) == s;
        free(methods);
        if (!has) continue;
        replace<Set>(c, s, [s, now](Set original) {
            return ^(NSColor *colour) {
                Deeper deeper;
                if (drawing && depth == 1) *now = shownColour(colour);
                original(colour, s);
            };
        });
    }
    free(classes);
}

static std::string textStyle(NSDictionary *a) {
    NSFont *font = a[NSFontAttributeName];
    NSParagraphStyle *style = a[NSParagraphStyleAttributeName];
    const double weight = [[font.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait] doubleValue];
    std::string out = " " + shown(font.pointSize) + (weight > 0.35 ? " bold" : weight > 0.27 ? " semibold" : weight > 0.1 ? " medium" : "");
    if (style.alignment == NSTextAlignmentCenter) out += " centred";
    if (style.lineBreakMode == NSLineBreakByTruncatingTail) out += " cut";
    return out + " " + shownColour(a[NSForegroundColorAttributeName]);
}

static std::string pathLine(NSBezierPath *path) { return shown(jl::rect(path.bounds)); }

static NSMenu *shownMenu;
static NSPoint menuCorner;

static void watchAppKit() {
    using Size = NSSize (*)(id, SEL, NSDictionary *);
    replace<Size>(NSString.class, @selector(sizeWithAttributes:), [](Size) {
        return ^(NSString *s, NSDictionary *a) { return jl::cg(widget::textSize(jl::str(s), ((NSFont *)a[NSFontAttributeName]).pointSize)); };
    });
    using AtPoint = void (*)(id, SEL, NSPoint, NSDictionary *);
    replace<AtPoint>(NSString.class, @selector(drawAtPoint:withAttributes:), [](AtPoint original) {
        return ^(NSString *s, NSPoint at, NSDictionary *a) {
            Deeper deeper;
            drew("text " + shown(jl::point(at)) + textStyle(a) + ": " + jl::str(s));
            original(s, @selector(drawAtPoint:withAttributes:), at, a);
        };
    });
    using InRect = void (*)(id, SEL, NSRect, NSDictionary *);
    replace<InRect>(NSString.class, @selector(drawInRect:withAttributes:), [](InRect original) {
        return ^(NSString *s, NSRect r, NSDictionary *a) {
            Deeper deeper;
            drew("text " + shown(jl::rect(r)) + textStyle(a) + ": " + jl::str(s));
            original(s, @selector(drawInRect:withAttributes:), r, a);
        };
    });

    using Draw = void (*)(id, SEL);
    replace<Draw>(NSBezierPath.class, @selector(fill), [](Draw original) {
        return ^(NSBezierPath *p) { Deeper deeper; drew("fill " + pathLine(p) + " " + fillColour); original(p, @selector(fill)); };
    });
    replace<Draw>(NSBezierPath.class, @selector(stroke), [](Draw original) {
        return ^(NSBezierPath *p) {
            Deeper deeper;
            drew("line " + pathLine(p) + " " + shown(p.lineWidth) + (p.lineCapStyle == NSLineCapStyleRound ? " round" : "") + " " + strokeColour);
            original(p, @selector(stroke));
        };
    });
    replace<Draw>(NSBezierPath.class, @selector(addClip), [](Draw original) {
        return ^(NSBezierPath *p) { Deeper deeper; drew("clip " + pathLine(p)); original(p, @selector(addClip)); };
    });
    replace<Draw>(NSShadow.class, @selector(set), [](Draw original) {
        return ^(NSShadow *s) {
            Deeper deeper;
            drew("shadow " + shown(s.shadowOffset.width) + "," + shown(s.shadowOffset.height) + " " + shown(s.shadowBlurRadius) + " " + shownColour(s.shadowColor));
            original(s, @selector(set));
        };
    });
    watchColour(@selector(setFill), fillColour);
    watchColour(@selector(setStroke), strokeColour);

    using Radial = void (*)(id, SEL, NSPoint, CGFloat, NSPoint, CGFloat, NSGradientDrawingOptions);
    replace<Radial>(NSGradient.class, @selector(drawFromCenter:radius:toCenter:radius:options:), [](Radial original) {
        return ^(NSGradient *g, NSPoint from, CGFloat inner, NSPoint to, CGFloat outer, NSGradientDrawingOptions options) {
            Deeper deeper;
            std::string line = "shade " + shown(jl::point(from)) + " " + shown(outer);
            for (NSInteger i = 0; i < g.numberOfColorStops; ++i) {
                NSColor *colour = nil;
                CGFloat location = 0;
                [g getColor:&colour location:&location atIndex:i];
                line += " " + shown(location) + " " + shownColour(colour);
            }
            drew(line);
            original(g, @selector(drawFromCenter:radius:toCenter:radius:options:), from, inner, to, outer, options);
        };
    });

    using Image = void (*)(id, SEL, NSRect, NSRect, NSCompositingOperation, CGFloat, BOOL, NSDictionary *);
    replace<Image>(NSImage.class, @selector(drawInRect:fromRect:operation:fraction:respectFlipped:hints:), [](Image original) {
        return ^(NSImage *i, NSRect to, NSRect from, NSCompositingOperation how, CGFloat fraction, BOOL flipped, NSDictionary *hints) {
            Deeper deeper;
            // A symbol has the size that the system gives it
            drew(i.accessibilityDescription ? "symbol " + jl::str(i.accessibilityDescription) : "image " + shown(jl::rect(to)) + " of " + shown(jl::rect(from)));
            original(i, @selector(drawInRect:fromRect:operation:fraction:respectFlipped:hints:), to, from, how, fraction, flipped, hints);
        };
    });
    using ShortImage = void (*)(id, SEL, NSRect, NSRect, NSCompositingOperation, CGFloat);
    replace<ShortImage>(NSImage.class, @selector(drawInRect:fromRect:operation:fraction:), [](ShortImage original) {
        return ^(NSImage *i, NSRect to, NSRect from, NSCompositingOperation how, CGFloat fraction) {
            Deeper deeper;
            drew("image " + shown(jl::rect(to)) + " of " + shown(jl::rect(from)));
            original(i, @selector(drawInRect:fromRect:operation:fraction:), to, from, how, fraction);
        };
    });

    using TimeText = NSString *(*)(id, SEL, NSDate *);
    replace<TimeText>(NSDateFormatter.class, @selector(stringFromDate:), [](TimeText) { return ^(NSDateFormatter *, NSDate *) { return @(widget::kTimeOfDay); }; });

    using PopUp = BOOL (*)(id, SEL, NSMenuItem *, NSPoint, NSView *);
    replace<PopUp>(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), [](PopUp) {
        return ^BOOL(NSMenu *menu, NSMenuItem *, NSPoint at, NSView *) { shownMenu = menu; menuCorner = at; return YES; };
    });
}

#pragma mark - The view and what is around it

@interface FakeEvent : NSEvent
@property (nonatomic) NSPoint at;
@property (nonatomic) NSEventType kind;
@property (nonatomic) CGFloat dy;
@property (nonatomic) BOOL precise;
@end
@implementation FakeEvent
- (NSPoint)locationInWindow { return _at; }
- (NSEventType)type { return _kind; }
- (NSEventModifierFlags)modifierFlags { return 0; }
- (NSInteger)clickCount { return 1; }
- (CGFloat)scrollingDeltaX { return 0; }
- (CGFloat)scrollingDeltaY { return _dy; }
- (BOOL)hasPreciseScrollingDeltas { return _precise; }
- (NSEventPhase)momentumPhase { return NSEventPhaseNone; }
@end

@interface WheelCatcher : NSView
@property (nonatomic) BOOL caught;
@end
@implementation WheelCatcher
- (void)scrollWheel:(NSEvent *)event { _caught = YES; }
@end

@interface WatchedWidgetView : ScrobbleWidgetView
@property (nonatomic) BOOL asked;
@end
@implementation WatchedWidgetView
- (void)setNeedsDisplay:(BOOL)needsDisplay {
    [super setNeedsDisplay:needsDisplay];
    _asked |= needsDisplay;
}
@end

@interface ScrobbleWidgetView (Tested)
@property (nonatomic, assign) CGFloat arrowOpacity;
@end

@interface DelegateNotes : NSObject <ScrobbleWidgetViewDelegate>
@property (nonatomic) std::vector<std::string> *notes;
@end
@implementation DelegateNotes
- (void)widgetViewRequestsRefresh:(ScrobbleWidgetView *)view { _notes->push_back("refresh"); }
- (void)widgetViewRequestsContextMenu:(ScrobbleWidgetView *)view atPoint:(NSPoint)point { _notes->push_back("context menu " + shown(jl::point(point))); }
- (void)widgetViewOpenLastFmProfile:(ScrobbleWidgetView *)view { _notes->push_back("open profile"); }
- (void)widgetView:(ScrobbleWidgetView *)view didSelectPeriod:(ScrobbleChartPeriod)period { _notes->push_back("period " + std::to_string(period)); }
- (void)widgetView:(ScrobbleWidgetView *)view didSelectType:(ScrobbleChartType)type { _notes->push_back("type " + std::to_string(type)); }
- (void)widgetView:(ScrobbleWidgetView *)view didClickAlbumAtIndex:(NSInteger)index { _notes->push_back("album " + std::to_string(index)); }
- (void)widgetView:(ScrobbleWidgetView *)view didSelectViewMode:(ScrobbleWidgetViewMode)mode { _notes->push_back("mode " + std::to_string(mode)); }
- (void)widgetView:(ScrobbleWidgetView *)view didSelectTrackCount:(NSInteger)count { _notes->push_back("count " + std::to_string(count)); }
- (void)widgetViewNavigatePreviousViewMode:(ScrobbleWidgetView *)view { _notes->push_back("previous mode"); }
- (void)widgetViewNavigateNextViewMode:(ScrobbleWidgetView *)view { _notes->push_back("next mode"); }
- (void)widgetView:(ScrobbleWidgetView *)view didClickRecentTrackAtIndex:(NSInteger)index { _notes->push_back("track " + std::to_string(index)); }
- (void)widgetViewToggleSlideshow:(ScrobbleWidgetView *)view { _notes->push_back("toggle slideshow"); }
- (void)widgetView:(ScrobbleWidgetView *)view didSelectSlideshowInterval:(NSInteger)seconds { _notes->push_back("interval " + std::to_string(seconds)); }
- (void)widgetView:(ScrobbleWidgetView *)view didToggleSlideshowScreen:(NSInteger)screen { _notes->push_back("screen " + std::to_string(screen)); }
@end

static NSImage *plainImage(jl::Size size) {
    return [NSImage imageWithSize:jl::cg(size) flipped:NO drawingHandler:^BOOL(NSRect) { return YES; }];
}

class ViewRig final : public widget::Rig {
public:
    ViewRig() {
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 900) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        around = [[WheelCatcher alloc] initWithFrame:NSMakeRect(0, 0, 900, 900)];
        window.contentView = around;
        view = [[WatchedWidgetView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
        [around addSubview:view];
        delegate = [DelegateNotes new];
        delegate.notes = &notes;
        view.delegate = delegate;
    }

    void set(const std::string &what, const widget::Arguments &a) override {
        using namespace widget;
        const auto on = [&](std::size_t i) { return whole(a.at(i)) != 0; };
        if (what == "size") {
            view.frame = NSMakeRect(0, 0, number(a.at(0)), number(a.at(1)));
        } else if (what == "state") {
            static NSArray *const states = @[@"loading", @"signed-out", @"empty", @"ready", @"error"];
            view.state = (ScrobbleWidgetState)[states indexOfObject:jl::ns(a.at(0))];
        } else if (what == "user") {
            view.username = a.empty() ? nil : jl::ns(a[0]);
        } else if (what == "picture") {
            view.profileImage = on(0) ? plainImage({64, 64}) : nil;
        } else if (what == "mode") {
            view.viewMode = (ScrobbleWidgetViewMode)whole(a.at(0));
            view.viewModeTitle = [ScrobbleWidgetView titleForViewMode:view.viewMode];
        } else if (what == "period") {
            view.currentPeriod = (ScrobbleChartPeriod)whole(a.at(0));
            view.periodTitle = [ScrobbleWidgetView titleForPeriod:view.currentPeriod];
        } else if (what == "type") {
            view.currentType = (ScrobbleChartType)whole(a.at(0));
            view.typeTitle = [ScrobbleWidgetView titleForType:view.currentType];
        } else if (what == "style") {
            [view setDisplayStyle:styleNamed(a.at(0)) animated:NO];
        } else if (what == "albums") {
            NSMutableArray *albums = [NSMutableArray array];
            for (const Album &one : widget::albums(whole(a.at(0)))) {
                TopAlbum *album = [TopAlbum new];
                album.name = jl::ns(one.name);
                album.artist = jl::ns(one.artist);
                album.playcount = one.plays;
                album.rank = one.rank;
                album.imageURL = ScrobbleURL(one.imageUrl);
                [albums addObject:album];
            }
            view.topAlbums = albums;
            loadPictures();
        } else if (what == "late-picture") {            // found on the artist's page, after the chart is shown
            view.topAlbums[(NSUInteger)whole(a.at(0))].imageURL = [NSURL URLWithString:jl::ns(widget::picture(0))];
        } else if (what == "plays") {
            NSMutableArray *tracks = [NSMutableArray array];
            for (const Play &one : widget::plays(whole(a.at(0)), a.size() > 1)) {
                RecentTrack *track = [RecentTrack new];
                track.name = jl::ns(one.name);
                track.artist = jl::ns(one.artist);
                track.imageURL = ScrobbleURL(one.imageUrl);
                track.isNowPlaying = one.now;
                track.scrobbleDate = [NSDate dateWithTimeIntervalSinceNow:-(double)one.secondsAgo];
                [tracks addObject:track];
            }
            view.recentTracks = tracks;
            loadPictures();
        } else if (what == "count") {
            view.recentTrackCount = whole(a.at(0));
        } else if (what == "today") {
            view.scrobbledToday = whole(a.at(0));
        } else if (what == "queued") {
            view.queueCount = whole(a.at(0));
        } else if (what == "updated") {
            view.lastUpdated = on(0) ? [NSDate date] : nil;
        } else if (what == "streak") {                  // days, to be continued, being looked for
            view.streakEnabled = YES;
            view.streakDays = whole(a.at(0));
            view.streakNeedsContinuation = on(1);
            view.streakDiscoveryInProgress = on(2);
        } else if (what == "message") {
            view.errorMessage = a.empty() ? nil : jl::ns(joined(a, " "));
        } else if (what == "refreshing") {
            view.isRefreshing = on(0);
        } else if (what == "slideshow") {               // on, seconds, screens
            view.slideshowActive = on(0);
            view.slideshowInterval = whole(a.at(1));
            view.slideshowScreens = whole(a.at(2));
        } else if (what == "arrows") {
            view.arrowOpacity = number(a.at(0));
        } else {
            note("unknown: " + what);
        }
    }

    void draw() override {
        // Not through display: it draws the canvas twice
        NSBitmapImageRep *into = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:800 pixelsHigh:600 bitsPerSample:8 samplesPerPixel:4
                                                                           hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:into];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context.CGContext flipped:YES];
        fillColour = strokeColour = "none";
        drawing = &notes;
        [view.subviews.lastObject drawRect:view.bounds];
        drawing = nullptr;
        [NSGraphicsContext restoreGraphicsState];
    }
    void enter() override { [view mouseEntered:event({}, NSEventTypeMouseEntered)]; }
    void leave() override {
        [view mouseExited:event({}, NSEventTypeMouseExited)];
    }
    void move(jl::Point at) override {
        view.asked = NO;
        [view mouseMoved:event(at, NSEventTypeMouseMoved)];
        if (view.asked) note("redraw");
    }
    void press(jl::Point at) override {
        shownMenu = nil;
        [view mouseDown:event(at, NSEventTypeLeftMouseDown)];
        noteMenu();
    }
    void rightPress(jl::Point at) override {
        shownMenu = nil;
        [view rightMouseDown:event(at, NSEventTypeRightMouseDown)];
        noteMenu();
    }
    void wheel(jl::Point at, double dy, bool precise) override {
        FakeEvent *e = event(at, NSEventTypeScrollWheel);
        e.dy = dy;
        e.precise = precise;
        view.asked = around.caught = NO;
        [view scrollWheel:e];
        if (view.asked) note("redraw");
        if (around.caught) note("passed on");
    }
    void choose(int item) override {
        NSMenuItem *chosen = [shownMenu itemAtIndex:item];
        if (!chosen.enabled) { note("disabled"); return; }
        [NSApp sendAction:chosen.action to:chosen.target from:chosen];
    }
    void animate(const std::string &style) override {
        [view setDisplayStyle:styleNamed(style) animated:YES];
        for (CALayer *layer in movingLayers()) {
            NSArray<CABasicAnimation *> *parts = (NSArray *)((CAAnimationGroup *)[layer animationForKey:@"transition"]).animations;
            const NSRect size = [parts[0].fromValue rectValue];
            const NSPoint centre = [parts[1].fromValue pointValue];
            note(shown(jl::Rect{centre.x - size.size.width / 2, centre.y - size.size.height / 2, size.size.width, size.size.height}) + " round " +
                 shown([parts[2].fromValue doubleValue]) + " to " + shown(jl::rect(layer.frame)) + " round " + shown(layer.cornerRadius) +
                 (layer.contents ? " picture" : ""));
        }
    }
    void animationEnds() override {
        for (int i = 0; i < 1000 && movingLayers().count > 0; ++i) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }

private:
    NSWindow *window;
    WheelCatcher *around;
    WatchedWidgetView *view;
    DelegateNotes *delegate;

    static ScrobbleDisplayStyle styleNamed(const std::string &name) { return name == "bubbles" ? ScrobbleDisplayStylePlayback2025 : ScrobbleDisplayStyleDefault; }
    FakeEvent *event(jl::Point at, NSEventType kind) {
        FakeEvent *e = [FakeEvent new];
        e.kind = kind;
        e.at = [view convertPoint:jl::cg(at) toView:nil];
        return e;
    }
    NSArray<CALayer *> *movingLayers() {
        return [view.layer.sublayers filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CALayer *l, NSDictionary *) {
            return [l animationForKey:@"transition"] != nil;
        }]] ?: @[];
    }
    void loadPictures() {
        NSMutableDictionary<NSURL *, NSImage *> *images = [NSMutableDictionary dictionary];
        for (int i = 0; i < 5; ++i)
            if (const auto size = widget::pictureSize(widget::picture(i))) images[[NSURL URLWithString:jl::ns(widget::picture(i))]] = plainImage(*size);
        view.albumImages = images;
    }
    void noteMenu() {
        if (!shownMenu) return;
        std::string line = "menu " + shown(jl::point(menuCorner)) + ":";
        for (NSMenuItem *item in shownMenu.itemArray) {
            if (item.isSeparatorItem) { line += " ---"; continue; }
            const std::string title = jl::str(item.title);
            line += std::string(" ") + (item.state == NSControlStateValueOn ? "*" : "") + (item.enabled ? "[" + title + "]" : "(" + title + ")");
        }
        note(line);
    }
};

TEST(widget_view) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        watchAppKit();
        widget::runAll([] { return std::make_unique<ViewRig>(); });
    }
}
