//
//  ViewLayoutTests.mm
//  foo_jl_biography_mac
//
//  Lays out, draws and clicks the real views, off screen, and writes what they do as lines "kind numbers | numbers".
//  core/biography/tests/fixtures/layouts.txt has those lines on record; core's LayoutTests reads the same file.
//  With --record the program writes it anew; do that only when the layout is meant to change.
//
//  Lines that contain the size of a text depend on the system's fonts. They are compared with the arithmetic below.
//

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "../src/Core/ArtistImage.h"
#import "../src/Core/ArtistImageCache.h"
#import "../src/UI/ArtistGalleryView.h"
#import "../src/UI/BiographyContentView.h"
#import "../src/UI/BiographyCreditView.h"
#import "../src/UI/BiographyEmptyView.h"
#import "../src/UI/BiographyErrorView.h"
#import "../src/UI/BiographyLoadingView.h"
#import "../src/UI/LightboxWindowController.h"
#import "Bridge.h"

#include "biography/BiographyText.h"
#include <string>
#include <vector>

using jl::biography::BiographySource;

static int g_failures = 0;
static int g_checks = 0;

static void check(BOOL ok, NSString *what) {
    g_checks++;
    if (ok) return;
    g_failures++;
    printf("FAIL %s\n", what.UTF8String);
}

#pragma mark - Image cache that only notes what it's asked

static NSMutableArray<NSString *> *g_loads;
static NSMutableArray<NSString *> *g_prefetched;
static NSMutableArray<void (^)(NSImage *, ArtistImageOutcome)> *g_waiting;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation ArtistImageCache
+ (instancetype)shared {
    static ArtistImageCache *cache = [[ArtistImageCache alloc] init];
    return cache;
}
- (NSImage *)cachedImageForURL:(NSURL *)url size:(ArtistImageCacheSize)size { return nil; }
- (void)loadImageFromURL:(NSURL *)url size:(ArtistImageCacheSize)size completion:(void (^)(NSImage *, ArtistImageOutcome))completion {
    [g_loads addObject:url.lastPathComponent];
    [g_waiting addObject:completion];
}
- (void)prefetchImages:(NSArray<NSURL *> *)urls size:(ArtistImageCacheSize)size {
    for (NSURL *url in urls) [g_prefetched addObject:url.lastPathComponent];
}
@end
#pragma clang diagnostic pop

static NSArray<ArtistImage *> *imagesNamed(NSString *prefix, NSUInteger count) {
    NSMutableArray *images = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        NSString *url = [NSString stringWithFormat:@"https://img.example/%@%lu", prefix, (unsigned long)i];
        [images addObject:[[ArtistImage alloc] initWithCore:{.url = jl::str(url), .thumbnailUrl = {}, .originalSize = {}}]];
    }
    return images;
}

#pragma mark - Time

static double g_later = 0;                     // seconds that have passed besides the real ones
static NSMutableArray<NSNumber *> *g_waits;    // of the timers
static void (^g_timer)(NSTimer *);             // the last one's block

/// In place of the system's, for the views too.
extern "C" __uint64_t clock_gettime_nsec_np(clockid_t clock) {
    timespec t;
    clock_gettime(clock, &t);
    return static_cast<__uint64_t>(t.tv_sec + g_later) * NSEC_PER_SEC + static_cast<__uint64_t>(t.tv_nsec);
}

#pragma mark - What gets drawn

static NSMutableArray<NSValue *> *g_ovals;
static NSMutableArray<NSValue *> *g_points;
static NSMutableArray<NSDictionary *> *g_texts;
static NSMutableArray<NSNumber *> *g_whites;    // the alpha of each translucent white that was made
static NSMutableArray<NSValue *> *g_icons;
static NSMutableArray<NSString *> *g_captions;
static NSRect g_imageTo, g_imageFrom;

@interface NotingImage : NSImage
@end
@implementation NotingImage
- (void)drawInRect:(NSRect)to fromRect:(NSRect)from operation:(NSCompositingOperation)op fraction:(CGFloat)fraction {
    g_imageTo = to;
    g_imageFrom = from;
}
@end

template <class Block> static IMP replace(Class cls, SEL selector, Block block) {
    return method_setImplementation(class_getInstanceMethod(cls, selector), imp_implementationWithBlock(block));
}

static void noteTimers() {
    g_waits = [NSMutableArray array];
    replace(object_getClass(NSTimer.class), @selector(scheduledTimerWithTimeInterval:repeats:block:), ^(id, NSTimeInterval wait, BOOL, void (^block)(NSTimer *)) {
        [g_waits addObject:@(round(wait))];
        g_timer = block;
        return [NSTimer timerWithTimeInterval:wait repeats:NO block:block];
    });
}

static void noteDrawing() {
    using Oval = NSBezierPath *(*)(id, SEL, NSRect);
    static Oval oval;
    oval = reinterpret_cast<Oval>(replace(object_getClass(NSBezierPath.class), @selector(bezierPathWithOvalInRect:), ^(id self, NSRect r) {
        [g_ovals addObject:[NSValue valueWithRect:r]];
        // An oval is made of points itself.
        NSMutableArray *points = g_points;
        g_points = nil;
        NSBezierPath *path = oval(self, @selector(bezierPathWithOvalInRect:), r);
        g_points = points;
        return path;
    }));
    using Add = void (*)(id, SEL, NSPoint);
    static Add move, line;
    move = reinterpret_cast<Add>(replace(NSBezierPath.class, @selector(moveToPoint:), ^(id self, NSPoint p) {
        [g_points addObject:[NSValue valueWithPoint:p]];
        move(self, @selector(moveToPoint:), p);
    }));
    line = reinterpret_cast<Add>(replace(NSBezierPath.class, @selector(lineToPoint:), ^(id self, NSPoint p) {
        [g_points addObject:[NSValue valueWithPoint:p]];
        line(self, @selector(lineToPoint:), p);
    }));
    using White = NSColor *(*)(id, SEL, CGFloat, CGFloat);
    static White white;
    white = reinterpret_cast<White>(replace(object_getClass(NSColor.class), @selector(colorWithWhite:alpha:), ^(id self, CGFloat w, CGFloat alpha) {
        if (w == 1) [g_whites addObject:@(alpha)];
        return white(self, @selector(colorWithWhite:alpha:), w, alpha);
    }));
    replace(NSImage.class, @selector(drawInRect:), ^(NSImage *self, NSRect to) { [g_icons addObject:[NSValue valueWithRect:to]]; });
    replace(NSString.class, @selector(drawInRect:withAttributes:), ^(NSString *self, NSRect, NSDictionary *) { [g_captions addObject:self]; });
    replace(NSString.class, @selector(drawAtPoint:withAttributes:), ^(NSString *self, NSPoint p, NSDictionary *attributes) {
        [g_texts addObject:@{@"text": self, @"at": [NSValue valueWithPoint:p],
                             @"size": [NSValue valueWithSize:[self sizeWithAttributes:attributes]],
                             @"colour": attributes[NSForegroundColorAttributeName]}];
    });
}

static void draw(NSView *view) {
    g_ovals = [NSMutableArray array];
    g_points = [NSMutableArray array];
    g_texts = [NSMutableArray array];
    g_whites = [NSMutableArray array];
    g_icons = [NSMutableArray array];
    g_captions = [NSMutableArray array];
    g_imageTo = g_imageFrom = NSZeroRect;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:8 pixelsHigh:8
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [view drawRect:view.bounds];
    [NSGraphicsContext restoreGraphicsState];
}

#pragma mark - Lines

using Numbers = std::vector<double>;
static NSMutableArray<NSString *> *g_lines;

static NSString *text(const Numbers &numbers) {
    NSMutableString *out = [NSMutableString string];
    for (const double n : numbers) [out appendFormat:@" %.17g", n];
    return out;
}
static NSString *line(NSString *kind, const Numbers &in, const Numbers &out) {
    return [NSString stringWithFormat:@"%@%@ |%@", kind, text(in), text(out)];
}
static void note(NSString *kind, const Numbers &in, const Numbers &out) { [g_lines addObject:line(kind, in, out)]; }

static void add(Numbers &n, NSRect r) { n.insert(n.end(), {r.origin.x, r.origin.y, r.size.width, r.size.height}); }
static void add(Numbers &n, NSSize s) { n.insert(n.end(), {s.width, s.height}); }
static void add(Numbers &n, NSPoint p) { n.insert(n.end(), {p.x, p.y}); }
template <class... T> static Numbers numbers(T... values) {
    Numbers n;
    (add(n, values), ...);
    return n;
}

static NSRect frameOf(NSView *view, NSString *key) { return [[view valueForKey:key] frame]; }

/// A view turns a negative width or height round, and so does this.
static NSRect asFrame(double x, double y, double w, double h) { return CGRectStandardize(NSMakeRect(x, y, w, h)); }

/// For lines that contain the size of a text: the same line, worked out here.
static NSString *workedOut(NSString *kind, const Numbers &in) {
    const double w = in[0], h = in[1];
    if ([kind isEqualToString:@"empty"] || [kind isEqualToString:@"loading"]) {
        const double side = [kind isEqualToString:@"empty"] ? 48 : 32, tw = in[2], th = in[3];
        const double top = h - (h - (side + 12 + th)) / 2;
        return line(kind, in, {(w - side) / 2, top - side, side, side, (w - tw) / 2, top - side - 12 - th, tw, th});
    }
    if ([kind isEqualToString:@"error"]) {
        const double y = h - (h - (in[3] + 8 + in[5])) / 2 - in[3];
        const Numbers out = {(w - in[2]) / 2, y, in[2], in[3], (w - in[4]) / 2, y - 8 - in[5], in[4], in[5]};
        return line(kind, in, out);
    }
    if ([kind isEqualToString:@"panel"]) {
        // The text keeps 60 points as long as the tags, then the pictures, can go for it.
        const double credit = 16 + (in[2] > 0 ? in[2] + 4 : 0), needed = credit + (in[3] != 0 ? 26 : 0) + in[4] + 60;
        const double strip = h >= needed || h >= credit + in[4] + 60 ? in[4] : 0, bar = MIN(h, h >= needed ? credit + (in[3] != 0 ? 26 : 0) : credit);
        return line(kind, in, numbers(asFrame(0, 0, w, bar), asFrame(0, h - strip, w, strip), asFrame(0, bar, w, h - bar - strip)));
    }
    if ([kind isEqualToString:@"bar"]) {
        double y = h - 8;
        Numbers out;
        if (in[2] >= 0) {
            y = MAX(0, y - in[2]);
            add(out, asFrame(12, y, w - 24, in[2]));
            y -= 4;
        }
        if (in[3] != 0) add(out, asFrame(12, y - 22, w - 24, 22));
        return line(kind, in, out);
    }
    if ([kind isEqualToString:@"busy"]) return line(kind, in, {(w - in[2]) / 2, (h - in[3]) / 2});
    if ([kind isEqualToString:@"counter"]) return line(kind, in, {(w - in[2]) / 2, 16});
    return nil;
}

static const std::vector<NSSize> kAreas = {{320, 400}, {333.5, 400.5}, {1200, 90}, {100, 30}, {0, 0}};

#pragma mark - Panels with a centred message

static void observeStatusViews() {
    for (const NSSize area : kAreas) {
        const NSRect frame = {NSZeroPoint, area};
        for (NSString *message in @[@"Nothing found for Quiet Harbour", @"x"]) {
            BiographyEmptyView *empty = [[BiographyEmptyView alloc] initWithFrame:frame];
            [empty setMessage:message];
            [empty layout];
            const NSRect label = frameOf(empty, @"messageLabel");
            note(@"empty", numbers(area, label.size), numbers(frameOf(empty, @"iconView"), label));
        }
        for (NSString *artist in @[@"", @"Quiet Harbour"]) {
            BiographyLoadingView *loading = [[BiographyLoadingView alloc] initWithFrame:frame];
            [loading setMessage:jl::ns(jl::biography::loadingMessage(jl::str(artist)))];
            [loading layout];
            const NSRect label = frameOf(loading, @"messageLabel");
            note(@"loading", numbers(area, label.size), numbers(frameOf(loading, @"spinner"), label));
        }
        for (NSString *message in @[@"You're offline. Nothing is saved for Quiet Harbour yet.", @"x"]) {
            BiographyErrorView *error = [[BiographyErrorView alloc] initWithFrame:frame];
            [error setMessage:message];
            [error layout];
            const NSRect label = frameOf(error, @"messageLabel"), button = frameOf(error, @"retryButton");
            note(@"error", numbers(area, label.size, button.size), numbers(label, button));
        }
    }
}

/// The width of JL Shell's inspector at its narrowest.
static void testNarrowPanel() {
    const NSRect frame = NSMakeRect(0, 0, 220, 300);
    BiographyEmptyView *empty = [[BiographyEmptyView alloc] initWithFrame:frame];
    BiographyLoadingView *loading = [[BiographyLoadingView alloc] initWithFrame:frame];
    [empty setMessage:@"Nothing found for The Quiet Harbour Orchestra of the Northern Isles"];
    BiographyErrorView *error = [[BiographyErrorView alloc] initWithFrame:frame];
    [error setMessage:@"You're offline. Nothing is saved for The Quiet Harbour Orchestra of the Northern Isles yet."];
    [loading setMessage:@"Loading biography for The Quiet Harbour Orchestra of the Northern Isles..."];
    for (NSView *view in @[empty, loading, error]) {
        [view layout];
        const NSRect text = frameOf(view, @"messageLabel");
        check(NSContainsRect(view.bounds, text) && text.size.height > 30, [view.className stringByAppendingString:@": a long name wraps"]);
    }
}

static void testTexts() {
    BiographyEmptyView *empty = [[BiographyEmptyView alloc] initWithFrame:NSZeroRect];
    BiographyLoadingView *loading = [[BiographyLoadingView alloc] initWithFrame:NSZeroRect];
    BiographyErrorView *error = [[BiographyErrorView alloc] initWithFrame:NSZeroRect];
    NSString *(^shown)(NSView *, NSString *) = ^(NSView *view, NSString *key) { return [[view valueForKey:key] stringValue]; };
    check([shown(empty, @"messageLabel") isEqual:@"No track playing"], @"empty view at first");
    [empty setMessage:@"Something"];
    check([shown(empty, @"messageLabel") isEqual:@"Something"], @"empty view with a message");
    [empty setMessage:nil];
    check([shown(empty, @"messageLabel") isEqual:@"No track playing"], @"empty view without a message");
    check([shown(loading, @"messageLabel") isEqual:@"Loading biography..."], @"loading view at first");
    [loading setMessage:jl::ns(jl::biography::loadingMessage("Ørjan 🦊"))];
    check([shown(loading, @"messageLabel") isEqual:@"Loading biography for Ørjan 🦊..."], @"loading view with a name");
    [loading setMessage:jl::ns(jl::biography::loadingMessage({}))];
    check([shown(loading, @"messageLabel") isEqual:@"Loading biography..."], @"loading view without a name");
    [error setMessage:@"You're offline."];
    check([shown(error, @"messageLabel") isEqual:@"You're offline."], @"error view with a message");
    check([[[error valueForKey:@"retryButton"] title] isEqual:@"Try Again"], @"and its button");
}

#pragma mark - Biography

struct Calendar final : jl::LocalCalendar {
    jl::CivilTime local(jl::WallTime) const override { return {}; }
    jl::WallTime startOfDay(jl::Date) const override { return {}; }
    std::string displayDate(jl::WallTime) const override { return "4 Oct"; }
};

static jl::biography::ArtistPage page(NSUInteger images, std::string text = "Slow songs.", BiographySource source = BiographySource::LastFm) {
    jl::biography::ArtistPage out{.who = {.name = "Quiet Harbour"}, .texts = {{.source = source, .text = std::move(text)}}};
    for (ArtistImage *image in imagesNamed(@"a", images)) out.images.push_back(image.core);
    return out;
}
static void show(BiographyContentView *view, const jl::biography::ArtistPage &page) { [view updateWithPage:page calendar:Calendar()]; }

static void observeContent() {
    for (const NSSize area : kAreas) {
        for (int parts = 0; parts < 8; parts++) {
            jl::biography::ArtistPage data = page(parts & 4 ? 2 : 0, "Slow songs.", parts & 1 ? BiographySource::LastFm : BiographySource::Unknown);
            for (int i = 0; parts & 2 && i < 12; i++) data.tags.push_back("tag " + std::to_string(i));
            BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:{NSZeroPoint, area}];
            show(view, data);
            [view layout];

            const NSRect bar = frameOf(view, @"bottomBar"), gallery = view.galleryView.frame;
            const bool credited = parts & 3;                       // the tags have one too
            const NSRect source = frameOf(view, @"creditView"), row = frameOf(view, @"tagsScrollView");
            check(!credited || source.size.height < 16 || area.width <= 100, @"one line if there is room");
            Numbers in = numbers(area);
            in.insert(in.end(), {credited ? MAX(14, source.size.height) : 0., parts & 2 ? 1. : 0., parts & 4 ? 120. : 0.});
            Numbers out = numbers(bar, gallery, frameOf(view, @"scrollView"));
            note(@"panel", in, out);

            const BOOL tagged = ![[view valueForKey:@"tagsScrollView"] isHidden];
            check(!tagged || parts & 2, @"no row without tags");
            check(view.galleryView.hidden == (gallery.size.height == 0), @"what has no room is hidden");
            in = numbers(bar.size);
            in.insert(in.end(), {credited ? source.size.height : -1, tagged ? 1. : 0.});
            out = {};
            if (credited) add(out, source);
            if (tagged) add(out, row);
            note(@"bar", in, out);
            check([[[view valueForKey:@"tagsStack"] arrangedSubviews] count] == (parts & 2 ? 10u : 0u), @"ten tags at most");
            if (tagged) check(frameOf(view, @"tagsStack").size.height == 22, @"the tags are as high as their row");
            check([[[view valueForKey:@"tagsStack"] superview] isKindOfClass:NSClipView.class], @"the tags scroll");
        }
    }
}

/// What is left out for want of room comes back with it.
static void testLowPanel() {
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 380, 600)];
    jl::biography::ArtistPage data = page(2);
    data.tags = {"ambient"};
    show(view, data);
    // T: tags, S: strip, C: credit
    NSString *(^parts)(CGFloat, CGFloat) = ^(CGFloat width, CGFloat height) {
        [view setFrameSize:NSMakeSize(width, height)];
        [view layoutSubtreeIfNeeded];
        check(frameOf(view, @"scrollView").size.height >= 60, @"the text has some lines");
        return [NSString stringWithFormat:@"%@%@%@", [[view valueForKey:@"tagsScrollView"] isHidden] ? @"" : @"T", view.galleryView.hidden ? @"" : @"S",
                                          [[view valueForKey:@"creditView"] isHidden] ? @"" : @"C"];
    };
    check([parts(380, 600) isEqual:@"TSC"], @"room for all");
    check([parts(280, 225) isEqual:@"SC"], @"first the tags go");
    check([parts(280, 200) isEqual:@"C"], @"then the pictures");
    check([parts(220, 120) isEqual:@"C"], @"never the credit");
    g_loads = [NSMutableArray array];
    show(view, data);
    data.images = page(3).images;
    show(view, data);
    check(g_loads.count == 0 && view.galleryView.hidden, @"nothing is loaded for a strip without room");
    check([parts(380, 600) isEqual:@"TSC"] && g_loads.count == 3, @"all is back");
}

static void testTextSize() {
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    show(view, page(1));
    NSTextView *article = [view valueForKey:@"textView"];
    BiographyCreditView *credit = [view valueForKey:@"creditView"];
    article.selectedRange = NSMakeRange(3, 5);
    const CGFloat before = credit.frame.size.height;
    view.textSize = 26;
    show(view, page(1));
    const auto size = [](NSTextView *text, NSUInteger at) { return [[text.textStorage attribute:NSFontAttributeName atIndex:at effectiveRange:nil] pointSize]; };
    check(size(article, 0) == 32 && size(article, article.string.length - 1) == 26, @"name and text");
    check(size(credit, 0) == 20 && credit.frame.size.height > before + 8, @"the credit, which gets the room");
    check([[view.galleryView valueForKey:@"itemViews"][0] captionSize] == 18, @"and the captions");
    check(NSEqualRanges(article.selectedRange, NSMakeRange(3, 5)), @"what is selected stays");
}

static void observeArticle() {
    struct Case { NSString *name, *text; BiographySource source; NSString *shown; NSColor *colour; NSString *line; };
    const Case cases[] = {
        {@"Ørjan 🦊", @"Slow songs.", BiographySource::Wikipedia, @"Slow songs.", NSColor.secondaryLabelColor, @"Text: Wikipedia"},
        {@"Ørjan 🦊", nil, BiographySource::Unknown, @"No biography available.", NSColor.tertiaryLabelColor, nil},
    };
    for (const Case &c : cases) {
        jl::biography::ArtistPage data{.who = {.name = jl::str(c.name)}};
        if (c.text) data.texts.push_back({.source = c.source, .text = jl::str(c.text)});
        BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
        show(view, data);
        NSTextStorage *text = [[view valueForKey:@"textView"] textStorage];
        check([text.string isEqual:[NSString stringWithFormat:@"%@\n\n%@", c.name, c.shown]], @"the article's text");
        const NSUInteger gap = c.name.length, body = gap + 2;
        check([[text attribute:NSFontAttributeName atIndex:0 effectiveRange:nil] isEqual:[NSFont boldSystemFontOfSize:16]], @"the name's font");
        check([[text attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:nil] isEqual:NSColor.labelColor], @"the name's colour");
        check([text attribute:NSForegroundColorAttributeName atIndex:gap effectiveRange:nil] == nil, @"the gap has no colour");
        check(![[text attribute:NSFontAttributeName atIndex:gap effectiveRange:nil] isEqual:[NSFont boldSystemFontOfSize:16]], @"the gap has the text system's font");
        check([[text attribute:NSFontAttributeName atIndex:body effectiveRange:nil] isEqual:[NSFont systemFontOfSize:13]], @"the text's font");
        check([[text attribute:NSForegroundColorAttributeName atIndex:body effectiveRange:nil] isEqual:c.colour], @"the text's colour");
        NSTextView *credit = [view valueForKey:@"creditView"];
        check(credit.hidden == (c.line == nil) && (!c.line || [credit.string isEqual:c.line]), @"the line with the source");
    }
}

#pragma mark - Credits

static NSMutableArray<NSString *> *g_opened;                       // in the browser
static NSMenu *g_menu;                                             // the last one that popped up

static void noteOpening() {
    g_opened = [NSMutableArray array];
    replace(NSWorkspace.class, @selector(openURL:), ^BOOL(id, NSURL *url) { [g_opened addObject:url.absoluteString]; return YES; });
    replace(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), ^BOOL(NSMenu *menu, NSMenuItem *, NSPoint, NSView *) { g_menu = menu; return YES; });
}

static NSEvent *mouse(NSEventType type, NSPoint at);
static NSWindow *windowWith(NSView *view);

/// Where these words stand, in the window.
static NSPoint placeOf(BiographyCreditView *credit, NSString *words) {
    const NSRange glyphs = [credit.layoutManager glyphRangeForCharacterRange:[credit.string rangeOfString:words] actualCharacterRange:nil];
    const NSRect place = [credit.layoutManager boundingRectForGlyphRange:NSMakeRange(glyphs.location, 1) inTextContainer:credit.textContainer];
    return [credit convertPoint:NSMakePoint(NSMidX(place), NSMidY(place)) toView:nil];
}
static void click(BiographyCreditView *credit, NSString *pressed, NSString *released) {
    [credit mouseDown:mouse(NSEventTypeLeftMouseDown, placeOf(credit, pressed))];
    [credit mouseUp:mouse(NSEventTypeLeftMouseUp, placeOf(credit, released))];
}

@interface NotingDelegate : NSObject <BiographyContentViewDelegate>
@property (nonatomic) int picked;
@end
@implementation NotingDelegate
- (void)contentView:(BiographyContentView *)view didPickTextOf:(BiographySource)source { self.picked = static_cast<int>(source); }
@end

@interface NotingParent : NSView
@property (nonatomic) int clicks;
@end
@implementation NotingParent
- (void)rightMouseDown:(NSEvent *)event { self.clicks++; }
@end

/// What has no menu of its own hands a right click on, until the panel shows its menu.
static void testRightClicks() {
    NotingParent *parent = [[NotingParent alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:parent.bounds];
    [parent addSubview:view];
    jl::biography::ArtistPage data = page(2);
    data.tags = {"ambient"};
    show(view, data);
    NSArray<NSView *> *all = @[[view valueForKey:@"creditView"], [[view valueForKey:@"tagsStack"] arrangedSubviews][0], view.galleryView, [view valueForKey:@"bottomBar"]];
    for (NSView *one in all) [one rightMouseDown:mouse(NSEventTypeRightMouseDown, NSMakePoint(5, 5))];
    check(parent.clicks == 4, [NSString stringWithFormat:@"right clicks: %d of 4", parent.clicks]);
}

static NSString *const kPowered = @"powered by AudioScrobbler and Last.fm";

static void testCredit() {
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 220, 400)];
    NSWindow *window = windowWith(view);
    BiographyCreditView *credit = [view valueForKey:@"creditView"];
    NotingDelegate *delegate = [[NotingDelegate alloc] init];
    view.delegate = delegate;
    jl::biography::ArtistPage data{.who = {.name = "Quiet Harbour"}, .tags = {"ambient"}, .lastFmUrl = "https://last.example/quiet"};
    show(view, data);
    check(!credit.hidden && [credit.string isEqual:[@"Tags " stringByAppendingString:kPowered]], @"Last.fm is named for its tags alone");
    click(credit, @"powered", @"Last.fm");
    check([g_opened isEqual:@[@"https://last.example/quiet"]], @"and linked");

    data.texts = {{.source = BiographySource::LastFm, .text = "Slow songs.", .credit = {.pageUrl = data.lastFmUrl}}};
    show(view, data);
    check([credit.string isEqual:[@"Text: Last.fm \u00B7 " stringByAppendingString:kPowered]], @"and for its text");
    data.texts.insert(data.texts.begin(), {.source = BiographySource::Wikipedia, .text = "A band.",
                                           .credit = {.licence = "CC BY-SA 4.0", .licenceUrl = "https://licence.example/", .pageUrl = "https://wiki.example/"}});
    show(view, data);
    const NSRect frame = credit.frame, text = [credit.layoutManager usedRectForTextContainer:credit.textContainer];
    check(frame.size.width == 196 && NSMaxX(text) <= 196 && frame.size.height >= text.size.height && frame.size.height > 20, @"a long one wraps");
    check(NSContainsRect([[view valueForKey:@"bottomBar"] bounds], frame), @"and is never cut");
    [g_opened removeAllObjects];
    click(credit, @"CC BY", @"SA 4.0");
    click(credit, @"Text", @"Text");
    click(credit, @"CC BY", @"powered");
    check([g_opened isEqual:@[@"https://licence.example/"]], @"only a click that begins and ends on the link");
    check(!credit.acceptsFirstResponder, @"it leaves the keyboard alone");

    // The source's name opens the menu.
    g_menu = nil;
    click(credit, @"Wikipedia", @"Wikipedia");
    check([[g_menu.itemArray valueForKey:@"title"] isEqual:(@[@"Last.fm", @"Wikipedia", @"", @"Open Source Page"])], @"the texts there are");
    check(g_menu.itemArray[1].state == NSControlStateValueOn, @"the one that shows");
    [g_menu performActionForItemAtIndex:0];
    check(delegate.picked == static_cast<int>(BiographySource::LastFm), @"another one");
    [g_menu performActionForItemAtIndex:3];
    check([g_opened.lastObject isEqual:@"https://wiki.example/"], @"or the page of this one");
    (void)window;
}

static jl::biography::ArtistImage photo(std::string author) {
    return {.url = "https://img.example/p", .source = BiographySource::WikimediaCommons,
            .credit = {.author = std::move(author), .licence = "CC BY-SA 4.0", .licenceUrl = "https://licence.example/", .pageUrl = "https://commons.example/"}};
}

/// A logo: this grey in its upper half, nothing below.
static NSImage *bar(uint8_t grey) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:64 pixelsHigh:64 bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:256 bitsPerPixel:32];
    memset(rep.bitmapData, 0, 256 * 64);
    for (int i = 0; i < 64 * 32; i++) {
        memset(rep.bitmapData + i * 4, grey ? 255 : 0, 3);
        rep.bitmapData[i * 4 + 3] = 255;
    }
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(64, 64)];
    [image addRepresentation:rep];
    return image;
}

static void testTileCredits() {
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    strip.images = @[[[ArtistImage alloc] initWithCore:photo("Itokyl")],
                     [[ArtistImage alloc] initWithCore:{.url = "https://img.example/f", .source = BiographySource::FanartTv}]];
    NSArray<NSView *> *items = [strip valueForKey:@"itemViews"];
    NSArray *captions = @[@"Itokyl \u00B7 CC BY-SA 4.0", @"Fanart.tv"];
    for (NSUInteger i = 0; i < 2; i++) {
        draw(items[i]);
        check(g_captions.count == 0, @"no picture, no caption");
        [items[i] setValue:[[NotingImage alloc] initWithSize:NSMakeSize(500, 300)] forKey:@"image"];
        draw(items[i]);
        check([g_captions isEqual:@[captions[i]]], @"each picture has its caption");
    }
    check([items[0].toolTip isEqual:@"Photo: Itokyl \u00B7 CC BY-SA 4.0 \u00B7 Wikimedia Commons"], @"all of it under the mouse");
    check(items[0].isAccessibilityElement && [items[0].accessibilityLabel isEqual:@"Picture 1 of 2, photo by Itokyl, CC BY-SA 4.0, Wikimedia Commons"], @"and for VoiceOver");

    // A logo is shown whole, a photo fills its tile.
    strip.images = @[[[ArtistImage alloc] initWithCore:{.url = "https://img.example/l", .type = jl::biography::ArtistImageType::Logo, .source = BiographySource::FanartTv}]];
    items = [strip valueForKey:@"itemViews"];
    [items[0] setValue:[[NotingImage alloc] initWithSize:NSMakeSize(480, 120)] forKey:@"image"];
    draw(items[0]);
    check(NSEqualRects(g_imageFrom, NSZeroRect) && NSEqualRects(g_imageTo, NSMakeRect(8, 45, 104, 26)), @"a logo isn't cropped");
    check([g_captions isEqual:@[@"Fanart.tv"]], @"and has its caption");

    // On a ground that it stands out from, also in the lightbox.
    const auto ground = [](NSView *view, NSPoint at) {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:static_cast<NSInteger>(view.bounds.size.width)
            pixelsHigh:static_cast<NSInteger>(view.bounds.size.height) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [view drawRect:view.bounds];
        [NSGraphicsContext restoreGraphicsState];
        return [rep colorAtX:static_cast<NSInteger>(at.x) y:rep.pixelsHigh - 1 - static_cast<NSInteger>(at.y)].redComponent;
    };
    for (const BOOL dark : {YES, NO}) {
        [items[0] setValue:bar(dark ? 0 : 1) forKey:@"image"];
        check((ground(items[0], {60, 40}) > 0.6) == dark, @"a dark logo has a light tile, a light one a dark tile");
        g_waiting = [NSMutableArray array];
        LightboxWindowController *box = [[LightboxWindowController alloc] initWithImages:strip.images initialIndex:0];
        NSView *view = [box valueForKey:@"lightboxView"];
        [box.window setFrame:NSMakeRect(0, 0, 400, 300) display:NO];
        g_waiting[0](bar(dark ? 0 : 1), ArtistImageOutcomeThere);
        [view layoutSubtreeIfNeeded];
        const NSRect credit = frameOf(view, @"creditView");
        check((ground(view, {200, NSMaxY(credit) + 8 + 2}) > 0.6) == dark, @"and stands out in the lightbox");
    }

    // The same picture whose credit was renewed.
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    jl::biography::ArtistPage data = page(0);
    for (const char *author : {"", "Itokyl"}) {
        data.images = {photo(author)};
        show(view, data);
    }
    check([[[view.galleryView valueForKey:@"itemViews"][0] toolTip] containsString:@"Itokyl"], @"the strip follows");
}

#pragma mark - Gallery strip

static NSEvent *mouse(NSEventType type, NSPoint at) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                           eventNumber:0 clickCount:1 pressure:1];
}

static NSWindow *windowWith(NSView *view) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:{NSZeroPoint, view.frame.size} styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.contentView = view;
    return window;
}

static void observeStrip() {
    for (const double width : {0., 100., 320., 333.5, 1200.}) {
        for (const NSUInteger count : {0, 1, 3, 12}) {
            ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, width, 120)];
            [strip layout];
            g_loads = [NSMutableArray array];
            strip.images = imagesNamed(@"", count);
            [strip layout];
            Numbers frames, loads;
            for (NSView *item in [strip valueForKey:@"itemViews"]) add(frames, item.frame);
            add(frames, [[strip valueForKey:@"galleryContentView"] frame].size);
            note(@"strip", {width, 120, static_cast<double>(count)}, frames);
            for (NSString *name in g_loads) loads.push_back(name.doubleValue);
            note(@"loads", {width, 120, static_cast<double>(count)}, loads);
            check(strip.galleryHeight == (count > 0 ? 120 : 0), @"height with images, none without");
            strip.isLoading = YES;
            check(strip.galleryHeight == 120 && [[strip valueForKey:@"itemViews"] count] == 3, @"three placeholders while loading");
        }
    }
    for (const double height : {0., 90., 121.5}) {
        ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, 320, height)];
        strip.images = imagesNamed(@"", 1);
        [strip layout];
        Numbers out = numbers([[[strip valueForKey:@"itemViews"] firstObject] frame]);
        add(out, [[strip valueForKey:@"galleryContentView"] frame].size);
        note(@"strip", {320, height, 1}, out);
    }
    for (const NSSize image : std::vector<NSSize>{{1000, 1000}, {1920, 1080}, {500, 900}, {120, 100}, {333, 777}, {1, 5000}, {0, 10}}) {
        NSView *item = [[NSClassFromString(@"ArtistGalleryItemView") alloc] initWithFrame:NSMakeRect(0, 0, 120, 100)];
        [item setValue:[[NotingImage alloc] initWithSize:image] forKey:@"image"];
        draw(item);
        note(@"crop", numbers(image, NSMakeSize(120, 100)), numbers(g_imageFrom));
    }
    for (const NSSize size : {NSMakeSize(120, 100), NSMakeSize(33, 50)}) {
        NSView *item = [[NSClassFromString(@"ArtistGalleryItemView") alloc] initWithFrame:{NSZeroPoint, size}];
        draw(item);
        check(g_icons.count == 1 && NSEqualRects(g_icons[0].rectValue, NSMakeRect((size.width - 24) / 2, (size.height - 24) / 2, 24, 24)),
              @"an item without an image has an icon in its middle");
        [item setValue:@YES forKey:@"isLoading"];
        draw(item);
        check(g_icons.count == 0, @"but not while it loads");
    }
    for (const NSPoint by : std::vector<NSPoint>{{0, 0}, {4.9, 0}, {5, 0}, {3, 4}, {-3, -3.9}, {0, -5}, {3.5, 3.5}, {3.6, 3.6}}) {
        NSView *item = [[NSClassFromString(@"ArtistGalleryItemView") alloc] initWithFrame:NSMakeRect(0, 0, 120, 100)];
        NSWindow *window = windowWith(item);
        __block int taps = 0;
        [item setValue:^(NSUInteger) { taps++; } forKey:@"onTap"];
        [item mouseDown:mouse(NSEventTypeLeftMouseDown, {50, 50})];
        [item mouseUp:mouse(NSEventTypeLeftMouseUp, {50 + by.x, 50 + by.y})];
        note(@"tap", {50, 50, 50 + by.x, 50 + by.y}, {static_cast<double>(taps)});
        [item mouseUp:mouse(NSEventTypeLeftMouseUp, {50, 50})];
        check(taps <= 1, @"a release without a press is no click");
        (void)window;
    }
}

// When a biography's strip is in sight, and with how many thumbnails or placeholders.
static void testStripVisibility() {
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    auto strip = [&](BOOL shown, NSUInteger items, CGFloat height) {
        return view.galleryView.hidden == !shown && [[view.galleryView valueForKey:@"itemViews"] count] == items && view.galleryView.galleryHeight == height;
    };
    check(strip(NO, 0, 0), @"no strip at first");
    jl::biography::ArtistPage loading = page(0);
    loading.imagesPending = true;
    show(view, loading);
    check(strip(YES, 3, 120), @"placeholders while there are none");
    show(view, page(2));
    check(strip(YES, 2, 120), @"the pictures");
    jl::biography::ArtistPage more = page(2);
    more.imagesPending = true;
    show(view, more);
    check(strip(YES, 2, 120), @"they stay while more may come");
    g_loads = [NSMutableArray array];
    NSArray *items = [[view.galleryView valueForKey:@"itemViews"] copy];
    show(view, page(2));
    check(g_loads.count == 0 && [[view.galleryView valueForKey:@"itemViews"] isEqual:items], @"the same pictures aren't loaded anew");
    show(view, page(0));
    check(strip(NO, 0, 0), @"no pictures hide it");
}

/// A page comes again with each answer. Who reads it mustn't lose his place.
static void testTextKeepsItsPlace() {
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    std::string text;
    for (int i = 0; i < 200; i++) text += "Slow songs from the north. ";
    show(view, page(1, text));
    NSTextView *article = [view valueForKey:@"textView"];
    NSScrollView *scroll = [view valueForKey:@"scrollView"];
    [article scrollPoint:NSMakePoint(0, 300)];
    article.selectedRange = NSMakeRange(30, 5);
    const CGFloat place = scroll.contentView.bounds.origin.y;
    check(place > 200, @"scrolled");
    show(view, page(1, text));
    check(scroll.contentView.bounds.origin.y == place && NSEqualRanges(article.selectedRange, NSMakeRange(30, 5)), @"the same text stays, and what is selected");
    jl::biography::ArtistPage noted = page(1, text);
    noted.texts[0].nameOnly = true;
    show(view, noted);
    check([article.string hasPrefix:@"Quiet Harbour\nMatched by name only\n\nSlow"], @"a note comes under the name");
    check(scroll.contentView.bounds.origin.y > 200, @"and doesn't move it to the start");
    show(view, page(1, text + "New."));
    check(scroll.contentView.bounds.origin.y < 1, @"another text is shown from its start");
}

static NSEvent *pressed(NSString *characters, unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil
                          characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:code];
}
static NSString *arrow(unichar key) { return [NSString stringWithCharacters:&key length:1]; }

@interface NotingStripDelegate : NSObject <ArtistGalleryViewDelegate>
@property (nonatomic, strong) NSMutableArray<NSNumber *> *opened;
@end
@implementation NotingStripDelegate
- (void)galleryView:(ArtistGalleryView *)view didSelectImageAtIndex:(NSUInteger)index { [self.opened addObject:@(index)]; }
@end

/// The keyboard and VoiceOver.
static void testStripWithoutAMouse() {
    g_waiting = [NSMutableArray array];
    NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:panel.bounds];
    [panel addSubview:strip];
    NSWindow *window = windowWith(panel);
    NotingStripDelegate *delegate = [[NotingStripDelegate alloc] init];
    delegate.opened = [NSMutableArray array];
    strip.delegate = delegate;
    check(!strip.acceptsFirstResponder, @"nothing to go to");
    strip.isLoading = YES;
    check(!strip.acceptsFirstResponder, @"nor among placeholders");
    for (NSView *item in [strip valueForKey:@"itemViews"]) check(!item.isAccessibilityElement, @"which VoiceOver passes by");
    strip.images = imagesNamed(@"", 12);
    [strip layoutSubtreeIfNeeded];
    NSArray<NSView *> *(^items)(void) = ^{ return [strip valueForKey:@"itemViews"]; };
    // The indexes of the tiles that have the keyboard.
    NSString *(^focused)(void) = ^{
        NSMutableArray *all = [NSMutableArray array];
        for (NSView *item in items()) if ([[item valueForKey:@"hasFocus"] boolValue]) [all addObject:[[item valueForKey:@"index"] stringValue]];
        return [all componentsJoinedByString:@" "];
    };
    for (NSView *item in items()) check(item.isAccessibilityElement && [item.accessibilityRole isEqual:NSAccessibilityButtonRole] && item.accessibilityLabel.length > 0, @"each is a button with a name");
    check([focused() isEqual:@""], @"no ring without the keyboard");
    check([window makeFirstResponder:strip] && [focused() isEqual:@"0"], @"the first one");
    [strip keyDown:pressed(arrow(NSRightArrowFunctionKey), kVK_RightArrow)];
    [strip keyDown:pressed(arrow(NSRightArrowFunctionKey), kVK_RightArrow)];
    [strip keyDown:pressed(arrow(NSLeftArrowFunctionKey), kVK_LeftArrow)];
    check([focused() isEqual:@"1"] && strip.accessibilityFocusedUIElement == items()[1] && items()[1].isAccessibilityFocused, @"arrows");
    [strip keyDown:pressed(@" ", kVK_Space)];
    [strip keyDown:pressed(arrow(NSEndFunctionKey), kVK_End)];
    [strip keyDown:pressed(@"\r", kVK_Return)];
    check([delegate.opened isEqual:(@[@1, @11])], @"Space and Return open");
    NSScrollView *scroll = [strip valueForKey:@"scrollView"];
    check(NSContainsRect(scroll.documentVisibleRect, items()[11].frame), @"it comes into sight");
    strip.images = [@[imagesNamed(@"new", 1)[0]] arrayByAddingObjectsFromArray:imagesNamed(@"", 12)];
    check([focused() isEqual:@"12"], @"the same picture keeps it");
    g_waiting = [NSMutableArray array];
    strip.images = imagesNamed(@"other", 3);
    [strip layoutSubtreeIfNeeded];
    check([focused() isEqual:@"0"], @"of others the first");
    g_waiting[0](nil, ArtistImageOutcomeNoPicture);
    check([focused() isEqual:@"1"], @"one that goes leaves it to the next");
    [items()[1] setAccessibilityFocused:YES];
    check([focused() isEqual:@"2"], @"VoiceOver moves it");
    check([items()[1] accessibilityPerformPress] && [delegate.opened.lastObject isEqual:@2], @"and presses");
    [window makeFirstResponder:nil];
    check([focused() isEqual:@""], @"the keyboard is elsewhere");
}

static void testStripScrolling() {
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    strip.images = imagesNamed(@"", 2);
    [strip layoutSubtreeIfNeeded];
    check(strip.layer.mask == nil, @"all is in sight");
    strip.images = imagesNamed(@"", 12);
    [strip layoutSubtreeIfNeeded];
    NSArray<NSNumber *> *(^edges)(void) = ^{ return [(CAGradientLayer *)strip.layer.mask locations]; };
    // How much of the strip shows at its edges.
    NSString *(^alphas)(void) = ^{
        NSMutableArray *all = [NSMutableArray array];
        for (id colour in [(CAGradientLayer *)strip.layer.mask colors]) [all addObject:@(CGColorGetAlpha((__bridge CGColorRef)colour)).stringValue];
        return [all componentsJoinedByString:@" "];
    };
    check([alphas() isEqual:@"1 1 1 0"] && fabs(edges()[2].doubleValue - (1 - 24. / 320)) < 1e-9 && strip.layer.mask.frame.size.width == 320, @"more on the right");
    NSScrollView *scroll = [strip valueForKey:@"scrollView"];
    void (^turn)(int) = ^(int lines) {
        CGEventRef event = CGEventCreateScrollWheelEvent(nullptr, kCGScrollEventUnitLine, 1, lines);
        [scroll scrollWheel:[NSEvent eventWithCGEvent:event]];
        CFRelease(event);
    };
    g_loads = [NSMutableArray array];
    turn(-5);
    check(scroll.documentVisibleRect.origin.x >= 40 && [alphas() isEqual:@"0 1 1 0"], @"an ordinary wheel goes sideways");
    turn(-100);
    check(NSMaxX(scroll.documentVisibleRect) == scroll.documentView.frame.size.width && [alphas() isEqual:@"0 1 1 1"] && g_loads.count > 0, @"to the end");
    turn(100);
    check(scroll.documentVisibleRect.origin.x == 0, @"and back");
}

/// The tiles' ground is a layer's colour, which doesn't change by itself.
static void testAppearance() {
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    NSWindow *window = windowWith(strip);
    strip.images = imagesNamed(@"", 1);
    const auto grey = [&] {
        NSColor *ground = [NSColor colorWithCGColor:[[strip valueForKey:@"itemViews"][0] layer].backgroundColor];
        return [ground colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent;
    };
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    const CGFloat light = grey();
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    check(light < 0.5 && grey() > 0.5, [NSString stringWithFormat:@"the ground follows: %g, %g", light, grey()]);
}

static void testThumbnails() {
    g_loads = [NSMutableArray array];
    g_waiting = [NSMutableArray array];
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    [strip layout];
    strip.images = imagesNamed(@"", 12);
    [strip layout];
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
    // The indexes of the thumbnails, those with an image in brackets.
    NSString *(^items)(void) = ^{
        NSMutableArray<NSString *> *all = [NSMutableArray array];
        for (NSView *item in [strip valueForKey:@"itemViews"]) {
            [all addObject:[NSString stringWithFormat:[item valueForKey:@"image"] ? @"[%@]" : @"%@", [item valueForKey:@"index"]]];
        }
        return [all componentsJoinedByString:@" "];
    };
    check([g_loads isEqual:(@[@"0", @"1", @"2", @"3", @"4"])], @"those in sight and two more");
    [[strip valueForKey:@"galleryContentView"] scrollPoint:NSMakePoint(400, 0)];
    check([g_loads isEqual:(@[@"0", @"1", @"2", @"3", @"4", @"5", @"6", @"7"])], @"scrolled: those that come into sight, each once");
    [strip setFrameSize:NSMakeSize(1200, 120)];
    [strip layout];
    check(g_loads.count == 12 && [NSSet setWithArray:g_loads].count == 12, @"wider: the rest");

    // Answers in any order.
    g_waiting[3](image, ArtistImageOutcomeThere);
    check([items() isEqual:@"0 1 2 [3] 4 5 6 7 8 9 10 11"], @"a thumbnail comes to its place");
    g_waiting[1](nil, ArtistImageOutcomeNoPicture);
    check([items() isEqual:@"0 2 [3] 4 5 6 7 8 9 10 11"], @"one that doesn't exist leaves the strip, the others keep their index");
    g_waiting[2](image, ArtistImageOutcomeThere);
    check([items() isEqual:@"0 [2] [3] 4 5 6 7 8 9 10 11"], @"and those after it find their place");
    g_waiting[0](nil, ArtistImageOutcomeFailed);
    [strip layout];
    check([items() hasPrefix:@"0 "] && g_loads.count == 12, @"one that failed stays and isn't asked for again at once");
    strip.isLoading = YES;
    g_waiting[4](image, ArtistImageOutcomeThere);
    check([items() isEqual:@"0 1 2"], @"placeholders take no picture");
    strip.isLoading = NO;
    check([items() isEqual:@"0 [2] [3] [4] 5 6 7 8 9 10 11"], @"but it is there after them");

    // The same pictures and one more, then another artist's.
    [g_loads removeAllObjects];
    strip.images = imagesNamed(@"", 13);
    check([items() isEqual:@"0 1 [2] [3] [4] 5 6 7 8 9 10 11 12"], @"what is there stays");
    check([g_loads containsObject:@"0"] && [g_loads containsObject:@"1"] && ![g_loads containsObject:@"2"], @"the others get another chance");
    strip.images = imagesNamed(@"other", 2);
    g_waiting[5](image, ArtistImageOutcomeThere);
    g_waiting[6](nil, ArtistImageOutcomeNoPicture);
    check([items() isEqual:@"0 1"], @"late thumbnails don't land in the next artist's strip");

    // None of them exists.
    BiographyContentView *view = [[BiographyContentView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    g_waiting = [NSMutableArray array];
    show(view, page(2));
    [view layout];
    check(view.galleryView.frame.size.height == 120, @"a strip");
    for (void (^answer)(NSImage *, ArtistImageOutcome) in [g_waiting copy]) answer(nil, ArtistImageOutcomeNoPicture);
    [view layoutSubtreeIfNeeded];
    check(view.galleryView.frame.size.height == 0, @"without thumbnails it takes no room");
}

/// A strip whose thumbnails all fit is never scrolled.
static void testThumbnailsThatFail() {
    g_loads = [NSMutableArray array];
    g_waiting = [NSMutableArray array];
    [g_waits removeAllObjects];
    NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 120)];
    ArtistGalleryView *strip = [[ArtistGalleryView alloc] initWithFrame:panel.bounds];
    [panel addSubview:strip];
    NSWindow *window = windowWith(panel);
    strip.images = imagesNamed(@"", 2);
    g_waiting[0](nil, ArtistImageOutcomeFailed);
    g_waiting[1](nil, ArtistImageOutcomeFailed);
    check(g_loads.count == 2 && [g_waits.lastObject isEqual:@10], @"asked for again in ten seconds");
    g_later += 11;
    g_timer(nil);
    check([g_loads isEqual:(@[@"0", @"1", @"0", @"1"])], @"both are");
    g_waiting[2](nil, ArtistImageOutcomeFailed);
    check([g_waits.lastObject isEqual:@20], @"then the pause is longer");
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
    g_waiting[3](image, ArtistImageOutcomeThere);
    panel.hidden = YES;
    g_later += 21;
    g_timer(nil);
    check(g_loads.count == 4, @"nothing is loaded for a hidden strip");
    panel.hidden = NO;
    check(g_loads.count == 5 && [g_loads.lastObject isEqual:@"0"], @"but when it is back");
    g_waiting[4](nil, ArtistImageOutcomeFailed);
    window.contentView = [[NSView alloc] init];                    // as a tab view does with the other tabs
    check(!panel.window && !panel.hiddenOrHasHiddenAncestor, @"out of the window, but not hidden");
    g_later += 41;
    g_timer(nil);
    check(g_loads.count == 5, @"nothing is loaded for a strip without a window");
    window.contentView = panel;
    check(g_loads.count == 6 && [g_loads.lastObject isEqual:@"0"], @"but when it has one again");
    const NSUInteger waits = g_waits.count;
    g_waiting[5](image, ArtistImageOutcomeThere);
    [strip layout];
    check(g_waits.count == waits && g_loads.count == 6, @"and that is all once they are there");
}

#pragma mark - Lightbox

static NSView *lightbox(NSSize area, NSSize image, BOOL left, BOOL right) {
    NSView *view = [[NSClassFromString(@"LightboxView") alloc] initWithFrame:{NSZeroPoint, area}];
    [view setValue:@(left) forKey:@"showLeftArrow"];
    [view setValue:@(right) forKey:@"showRightArrow"];
    [view setValue:@"3 / 12" forKey:@"counterText"];
    if (image.width > 0) [view setValue:[[NotingImage alloc] initWithSize:image] forKey:@"image"];
    else [view setValue:@YES forKey:@"isLoading"];
    return view;
}

static void observeLightbox() {
    const std::vector<NSSize> areas = {{1440, 900}, {1512, 981.5}, {300, 200}};
    for (const NSSize area : areas) {
        for (const NSSize image : std::vector<NSSize>{{2048, 1365}, {640, 480}, {700, 2048}, {1, 1}, {1280, 820}, {1279.5, 333}}) {
            NSView *view = lightbox(area, image, YES, YES);
            draw(view);
            note(@"image", numbers(area, image), numbers(g_imageTo));
            check(NSEqualRects(g_imageFrom, NSZeroRect), @"the whole image is drawn");
            NSDictionary *counter = g_texts.firstObject;
            check(g_texts.count == 1 && [counter[@"text"] isEqual:@"3 / 12"], @"the counter is drawn");
            note(@"counter", numbers(area, [counter[@"size"] sizeValue]), numbers([counter[@"at"] pointValue]));
        }
        NSView *view = lightbox(area, NSZeroSize, YES, YES);
        draw(view);
        Numbers out;
        for (NSValue *oval in g_ovals) add(out, oval.rectValue);
        for (NSValue *point in g_points) add(out, point.pointValue);
        note(@"arrows", numbers(area), out);
        NSDictionary *busy = g_texts.firstObject;
        check([busy[@"text"] isEqual:@"Loading..."], @"says that it loads");
        note(@"busy", numbers(area, [busy[@"size"] sizeValue]), numbers([busy[@"at"] pointValue]));
        view = lightbox(area, NSZeroSize, NO, NO);
        draw(view);
        check(g_ovals.count == 0 && g_points.count == 0, @"hidden arrows aren't drawn");
    }

    // Clicks: 0 nothing, 1 previous, 2 next, 3 close.
    const NSSize area = areas[0];
    const std::vector<NSPoint> points = {{20, 430}, {19.9, 430}, {59.9, 469.9}, {60, 450}, {40, 470}, {1380, 430}, {1379.9, 440}, {1419.9, 469.9},
                                         {1420, 450}, {720, 450}, {5, 5}, {400, 210}, {399.9, 210}, {1039.9, 689.9}, {1040, 300}, {500, 690}};
    for (int shown = 0; shown < 4; shown++) {
        for (const BOOL loading : {NO, YES}) {
            NSView *view = lightbox(area, loading ? NSZeroSize : NSMakeSize(640, 480), shown & 1, shown & 2);
            NSWindow *window = windowWith(view);
            __block int action = 0;
            [view setValue:^{ action = 1; } forKey:@"onLeftClick"];
            [view setValue:^{ action = 2; } forKey:@"onRightClick"];
            [view setValue:^{ action = 3; } forKey:@"onBackgroundClick"];
            [view mouseDown:mouse(NSEventTypeLeftMouseDown, {720, 450})];
            check(action == 3, @"before it has drawn, any click closes");
            draw(view);
            for (const NSPoint p : points) {
                action = 0;
                [view mouseDown:mouse(NSEventTypeLeftMouseDown, p)];
                Numbers in = numbers(area, loading ? NSZeroSize : NSMakeSize(640, 480));
                in.insert(in.end(), {shown & 1 ? 1. : 0., shown & 2 ? 1. : 0., p.x, p.y});
                note(@"click", in, {static_cast<double>(action)});
            }
            for (const auto &[code, expected] : std::vector<std::pair<int, int>>{
                     {kVK_LeftArrow, shown & 1 ? 1 : 0}, {kVK_RightArrow, shown & 2 ? 2 : 0}, {kVK_Escape, 3}}) {
                action = 0;
                [view keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0
                                                context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code]];
                check(action == expected, [NSString stringWithFormat:@"key %d with arrows %d", code, shown]);
            }
            // While the next image loads, the last one's rectangle still decides.
            if (!loading) {
                [view setValue:nil forKey:@"image"];
                draw(view);
                action = 0;
                [view mouseDown:mouse(NSEventTypeLeftMouseDown, {720, 450})];
                check(action == 0, @"a click where the last image was does nothing");
            }
            // The arrow under the mouse has a brighter circle. The last white is the counter's.
            for (const NSPoint p : std::vector<NSPoint>{{30, 440}, {720, 450}, {1400, 440}, {30, 440}, {1400, 440}, {5, 5}}) {
                [view mouseMoved:mouse(NSEventTypeMouseMoved, p)];
                draw(view);
                NSMutableArray *expected = [NSMutableArray array];
                if (shown & 1) [expected addObject:p.x == 30 ? @0.3 : @0.15];
                if (shown & 2) [expected addObject:p.x == 1400 ? @0.3 : @0.15];
                [expected addObject:@0.7];
                check([g_whites isEqual:expected], [NSString stringWithFormat:@"hover at %g with arrows %d", p.x, shown]);
            }
            (void)window;
        }
    }
}

static void testLightboxCredit() {
    g_waiting = [NSMutableArray array];
    NSArray *images = @[[[ArtistImage alloc] initWithCore:photo("Itokyl")], [[ArtistImage alloc] initWithCore:photo("")]];
    LightboxWindowController *box = [[LightboxWindowController alloc] initWithImages:images initialIndex:0];
    NSView *view = [box valueForKey:@"lightboxView"];
    [box.window setFrame:NSMakeRect(0, 0, 1440, 900) display:NO];
    BiographyCreditView *credit = [view valueForKey:@"creditView"];
    __block int closed = 0;
    [view setValue:^{ closed++; } forKey:@"onBackgroundClick"];
    [view layoutSubtreeIfNeeded];
    check(credit.hidden, @"no picture yet, no credit");
    g_waiting[0]([[NotingImage alloc] initWithSize:NSMakeSize(640, 480)], ArtistImageOutcomeThere);
    [view layoutSubtreeIfNeeded];
    draw(view);
    check(!credit.hidden && [credit.string isEqual:@"Photo: Itokyl \u00B7 CC BY-SA 4.0 \u00B7 Wikimedia Commons"], @"the picture's credit");
    check(NSMaxY(credit.frame) == NSMinY(g_imageTo) - 8 && credit.frame.size.height > 10, @"right under it");
    check([view.accessibilityLabel hasSuffix:@"Picture 1 of 2, photo by Itokyl, CC BY-SA 4.0, Wikimedia Commons"], @"and for VoiceOver");
    [g_opened removeAllObjects];
    click(credit, @"Wikimedia", @"Commons");
    [view mouseDown:mouse(NSEventTypeLeftMouseDown, [credit convertPoint:NSMakePoint(3, 3) toView:nil])];
    check([g_opened isEqual:@[@"https://commons.example/"]] && closed == 0, @"a click on it opens the page and doesn't close the window");
    [box showNextImage];
    [view layoutSubtreeIfNeeded];
    check(credit.hidden, @"the next one loads");
    g_waiting.lastObject([[NotingImage alloc] initWithSize:NSMakeSize(640, 480)], ArtistImageOutcomeThere);
    [view layoutSubtreeIfNeeded];
    check(!credit.hidden && [credit.string hasPrefix:@"Photo: Unknown author"], @"and has its own");
    NSArray<NSAccessibilityCustomAction *> *actions = view.accessibilityCustomActions;
    check([[actions valueForKey:@"name"] isEqual:(@[@"Previous Picture", @"Close"])], @"what VoiceOver can do");
    check(actions[0].handler() && box.currentIndex == 0, @"it goes back");
    check(actions[1].handler() && closed == 1, [NSString stringWithFormat:@"and closes: %d", closed]);
}

static void testLightboxNavigation() {
    g_loads = [NSMutableArray array];
    g_waiting = [NSMutableArray array];
    g_prefetched = [NSMutableArray array];
    LightboxWindowController *box = [[LightboxWindowController alloc] initWithImages:imagesNamed(@"", 3) initialIndex:9];
    __block NSView *view = [box valueForKey:@"lightboxView"];
    BOOL (^shows)(NSString *, BOOL, BOOL) = ^BOOL(NSString *counter, BOOL left, BOOL right) {
        return [[view valueForKey:@"counterText"] isEqual:counter] && [[view valueForKey:@"showLeftArrow"] boolValue] == left
            && [[view valueForKey:@"showRightArrow"] boolValue] == right;
    };
    check(box.currentIndex == 2 && box.imageCount == 3, @"an index beyond the end is the last");
    check(shows(@"3 / 3", YES, NO), @"last image");
    check([g_loads isEqual:@[@"2"]] && [g_prefetched isEqual:@[@"1"]], @"loads the image, then the one before");
    [box showNextImage];
    check(box.currentIndex == 2 && g_loads.count == 1, @"nothing after the last");
    [box showPreviousImage];
    check(shows(@"2 / 3", YES, YES), @"middle image");
    check([g_loads.lastObject isEqual:@"1"] && [g_prefetched isEqual:(@[@"1", @"0", @"2"])], @"neighbours: previous, then next");
    g_waiting[0]([[NSImage alloc] initWithSize:NSMakeSize(1, 1)], ArtistImageOutcomeThere);
    check([view valueForKey:@"image"] == nil, @"an image that comes too late isn't shown");
    g_waiting[1]([[NSImage alloc] initWithSize:NSMakeSize(1, 1)], ArtistImageOutcomeThere);
    check([view valueForKey:@"image"] != nil, @"the current one is");
    [box showPreviousImage];
    NSArray *(^message)(void) = ^{
        draw(view);
        return [g_texts valueForKey:@"text"];
    };
    check([message() isEqual:(@[@"Loading...", @"1 / 3"])], @"loading");
    check([g_texts[0][@"colour"] isEqual:NSColor.whiteColor], @"white on black in any appearance");
    g_waiting[2](nil, ArtistImageOutcomeFailed);
    check([message() isEqual:(@[@"This picture can't be loaded.", @"1 / 3"])], @"a picture that fails says so");
    [box showNextImage];
    check([message() isEqual:(@[@"Loading...", @"2 / 3"])], @"but not the next one");
    [box showPreviousImage];
    [box showPreviousImage];
    check(box.currentIndex == 0 && shows(@"1 / 3", NO, YES), @"first image");
    check(box.window.canBecomeKeyWindow, @"the window can become key, so that the keys arrive");
    NSWindow *parent = windowWith([[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)]);   // never on the screen
    [parent addChildWindow:box.window ordered:NSWindowAbove];
    __block int dismissed = 0;
    box.onDismiss = ^{ dismissed++; };
    [box closeLightbox];
    [box closeLightbox];
    check(dismissed == 1, @"dismissed once");
    check(parent.childWindows.count == 0, @"its parent is rid of it");
    LightboxWindowController *one = [[LightboxWindowController alloc] initWithImages:imagesNamed(@"", 1) initialIndex:0];
    view = [one valueForKey:@"lightboxView"];
    check(shows(@"1 / 1", NO, NO), @"a single image");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        noteDrawing();
        noteTimers();
        noteOpening();
        g_lines = [NSMutableArray array];
        testTexts();
        observeStatusViews();
        observeContent();
        observeArticle();
        observeStrip();
        testStripVisibility();
        testStripWithoutAMouse();
        testStripScrolling();
        testAppearance();
        testLowPanel();
        testTextSize();
        testTextKeepsItsPlace();
        testThumbnails();
        testThumbnailsThatFail();
        testCredit();
        testRightClicks();
        testTileCredits();
        testNarrowPanel();
        observeLightbox();
        testLightboxNavigation();
        testLightboxCredit();

        NSString *path = @JL_FIXTURES "/layouts.txt";
        if (argc > 1 && strcmp(argv[1], "--record") == 0) {
            NSString *all = [[NSOrderedSet orderedSetWithArray:g_lines].array componentsJoinedByString:@"\n"];
            [[all stringByAppendingString:@"\n"] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            NSString *all = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            NSSet *recorded = [NSSet setWithArray:[all componentsSeparatedByString:@"\n"]];
            for (NSString *l in g_lines) {
                NSArray<NSString *> *words = [[l componentsSeparatedByString:@" |"][0] componentsSeparatedByString:@" "];
                Numbers in;
                for (NSUInteger i = 1; i < words.count; i++) in.push_back(words[i].doubleValue);
                NSString *expected = workedOut(words[0], in);
                check(expected ? [l isEqual:expected] : [recorded containsObject:l],
                      [NSString stringWithFormat:@"%@\n  expected %@", l, expected ?: @"a line in layouts.txt"]);
            }
            check(g_lines.count > 200, @"the views were observed");
        }
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
