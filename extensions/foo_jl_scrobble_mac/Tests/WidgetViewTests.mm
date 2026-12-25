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
#include <set>

#import "../src/UI/ScrobbleWidgetView.h"

#include "Bridge.h"
#include "Services.h"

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
@property (nonatomic) NSEventModifierFlags held;
@property (nonatomic) CGFloat dy;
@property (nonatomic) BOOL precise;
@end
@implementation FakeEvent
- (NSPoint)locationInWindow { return _at; }
- (NSEventType)type { return _kind; }
- (NSEventModifierFlags)modifierFlags { return _held; }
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

@interface DelegateNotes : NSObject <ScrobbleWidgetViewDelegate>
@property (nonatomic) std::vector<std::string> *notes;
@property (nonatomic) std::shared_ptr<jl::scrobble::WidgetViewModel> model;
@property (nonatomic) jl::scrobble::WidgetMenu menu;        // asked for last
@property (nonatomic) NSDictionary<NSString *, NSImage *> *pictures;
@property (nonatomic) NSImage *profilePicture;
@end
@implementation DelegateNotes
- (void)widgetView:(ScrobbleWidgetView *)view performs:(const jl::scrobble::WidgetAction &)action { _notes->push_back(widget::shown(action)); }
- (std::vector<jl::MenuItem>)widgetView:(ScrobbleWidgetView *)view itemsOfMenu:(jl::scrobble::WidgetMenu)menu {
    _menu = menu;
    return itemsOf(menu, _model->choices());
}
- (NSImage *)widgetView:(ScrobbleWidgetView *)view pictureAt:(const std::string &)url { return _pictures[jl::ns(url)]; }
- (NSImage *)profilePictureOfWidgetView:(ScrobbleWidgetView *)view { return _profilePicture; }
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
        const auto timeOfDay = jl::makeCalendar({.date = jl::DateStyle::None, .time = jl::DateStyle::Short});
        model = std::make_shared<jl::scrobble::WidgetViewModel>(jl::makeTextMeasurer(), jl::makeClock(), timeOfDay);
        view = [[WatchedWidgetView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300) model:model];
        [around addSubview:view];
        delegate = [DelegateNotes new];
        delegate.notes = &notes;
        delegate.model = model;
        NSMutableDictionary *pictures = [NSMutableDictionary dictionary];
        for (int i = 0; i < 5; ++i)
            if (const auto size = widget::pictureSize(widget::picture(i))) pictures[jl::ns(widget::picture(i))] = plainImage(*size);
        delegate.pictures = pictures;
        view.delegate = delegate;
    }

    void set(const std::string &what, const widget::Arguments &a) override {
        if (what == "size") view.frame = NSMakeRect(0, 0, widget::number(a.at(0)), widget::number(a.at(1)));
        else if (what == "picture") {
            delegate.profilePicture = widget::whole(a.at(0)) ? plainImage({64, 64}) : nil;
            model->info.hasProfilePicture = delegate.profilePicture != nil;
        } else if (!widget::set(*model, *jl::wallTime([NSDate date]), what, a)) note("unknown: " + what);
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
    void press(jl::Point at) override { press(at, 0); }
    void press(jl::Point at, NSEventModifierFlags held) {
        shownMenu = nil;
        FakeEvent *e = event(at, NSEventTypeLeftMouseDown);
        e.held = held;
        [view mouseDown:e];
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
        [view changeStyleTo:widget::styleNamed(style)];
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
    std::shared_ptr<jl::scrobble::WidgetViewModel> model;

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
    void noteMenu() {
        if (!shownMenu) return;
        if (delegate.menu == jl::scrobble::WidgetMenu::Context) {
            note("context menu " + shown(jl::point(menuCorner)));
            return;
        }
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

// The button that toggles the slideshow opens its menu instead
TEST(control_click) {
    @autoreleasepool {
        watchAppKit();
        ViewRig rig;
        rig.set("size", {"420", "360"});
        rig.set("state", {"ready"});
        rig.draw();
        std::set<std::string> plain, held, right;
        for (double x = 1; x < 420; x += 6) {
            rig.notes.clear();
            rig.press({x, 20});
            const std::vector<std::string> notes = std::exchange(rig.notes, {});
            if (notes != std::vector<std::string>{"toggle slideshow"}) continue;
            plain.insert(notes.front());
            rig.press({x, 20}, NSEventModifierFlagControl);
            held.insert(joined(std::exchange(rig.notes, {}), "/"));
            rig.rightPress({x, 20});
            right.insert(joined(std::exchange(rig.notes, {}), "/"));
        }
        CHECK_EQ(plain.size(), 1);
        CHECK(held == right);
        CHECK(!held.empty() && held.begin()->starts_with("menu "));
    }
}
