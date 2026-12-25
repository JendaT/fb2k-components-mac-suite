//
//  AlbumArtViewTests.mm
//  foo_jl_album_art_mac
//
//  The root view from the outside: Classic's picture and arrows, and the
//  footer under both views. What it draws where, which parts it draws again,
//  what a click means, and its moving dots. The whole must be
//  Reference/album-art-view.txt, which was recorded from the view as it was
//  before its rules moved to core.
//
//  JL_STORY_PICTURES names a folder for the pictures that it looks at.
//

#pragma clang diagnostic ignored "-Wnullability-completeness"

#include "ViewStory.h"
#include "../src/UI/AlbumArtView.mm"

using namespace story;

@interface WatchedView : AlbumArtView
@end
@implementation WatchedView
static bool g_watching = true, g_waiting = false;                  // while it waits, AppKit too asks for a redraw
- (void)setNeedsDisplay:(BOOL)on { if (g_watching && !g_waiting && lines.back() != "  draws everything") note("draws everything"); }
- (void)setNeedsDisplayInRect:(NSRect)rect { if (g_watching) note("draws " + shown(rect)); }
@end

@interface RootStory : NSObject <AlbumArtViewDelegate>
@end
@implementation RootStory
- (void)albumArtViewNavigatePrevious:(AlbumArtView *)view { note("back"); }
- (void)albumArtViewNavigateNext:(AlbumArtView *)view { note("on"); }
- (void)albumArtView:(AlbumArtView *)view didSelectThumbnailAtIndex:(NSInteger)index { note("thumbnail " + std::to_string(index)); }
- (void)albumArtViewDidRequestCancelSearch:(AlbumArtView *)view { note("cancel"); }
- (void)albumArtViewRequestsContextMenu:(AlbumArtView *)view atPoint:(NSPoint)point { note("menu at " + number(point.x) + " " + number(point.y)); }
- (void)albumArtViewFooterStateDidChange:(AlbumArtView *)view { note("footer state " + std::to_string(view.footerState)); }
@end

@interface VisibilityStory : NSObject <AlbumArtViewDelegate>
@property (nonatomic) int changes;
@end
@implementation VisibilityStory
- (void)albumArtViewVisibilityDidChange:(AlbumArtView *)view { _changes++; }
@end

namespace {

NSImage *filled(NSColor *colour, NSSize size) {
    NSImage *image = [[NSImage alloc] initWithSize:size];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size.width pixelsHigh:(NSInteger)size.height bitsPerSample:8 samplesPerPixel:4
                                                                      hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [colour setFill];
    NSRectFill(NSMakeRect(0, 0, size.width, size.height));
    [NSGraphicsContext restoreGraphicsState];
    [image addRepresentation:rep];
    return image;
}
// Those behind the labels have none.
void showThumbnails(AlbumArtView *view, NSArray<NSImage *> *images, const std::vector<std::string> &labels = {}) {
    std::vector<jl::album_art::FooterThumbnail> thumbnails;
    for (NSImage *image in images) {
        const size_t i = thumbnails.size();
        thumbnails.push_back({.picture = jl::album_art::AnyPicture((__bridge_retained void *)image, CFRelease), .size = jl::size(image.size),
                              .label = i < labels.size() ? std::optional(labels[i]) : std::nullopt});
    }
    view.footer.showThumbnails(std::move(thumbnails));
}

class Root {
public:
    explicit Root(NSSize size) : window(StoryMakeWindow(size)), told([RootStory new]) {
        view = [[WatchedView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        view.delegate = told;
        [window.contentView addSubview:view];
    }
    ~Root() {
        view.delegate = nil;
        g_watching = false;
        [view removeFromSuperview];
        g_watching = true;
    }

    void enter() const { act("enter"), [view mouseEntered:[StoryEvent new]]; }
    void leave() const { act("leave"), [view mouseExited:[StoryEvent new]]; }
    void move(double x, double y) const {
        act("move " + number(x) + " " + number(y));
        [view mouseMoved:at(x, y)];
    }
    void press(double x, double y) const {
        act("press " + number(x) + " " + number(y));
        [view mouseDown:at(x, y)];
    }
    void toThePress(double x, double y) const {
        move(x, y);
        press(x, y);
    }
    StoryEvent *at(double x, double y) const {
        StoryEvent *event = [StoryEvent new];
        event.storyLocation = [view convertPoint:NSMakePoint(x, y) toView:nil];
        return event;
    }

    // Two pixels a point, all of it
    NSBitmapImageRep *drawn() const {
        const NSRect all = view.bounds;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)all.size.width * 2 pixelsHigh:(NSInteger)all.size.height * 2 bitsPerSample:8
                                                                   samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = all.size;
        g_watching = false;
        [view cacheDisplayInRect:all toBitmapImageRep:rep];
        g_watching = true;
        if (NSString *folder = NSProcessInfo.processInfo.environment[@"JL_STORY_PICTURES"]) {
            static int number = 0;
            NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%03d.png", ++number]];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
        }
        return rep;
    }
    // The pixels of a colour as a rectangle in points. Colours here are pure, or grey.
    static std::string where(NSBitmapImageRep *rep, NSInteger rows, bool (*is)(double r, double g, double alpha)) {
        NSInteger left = NSIntegerMax, top = NSIntegerMax, right = -1, bottom = -1;
        for (NSInteger y = 0; y < rows; y++) {
            for (NSInteger x = 0; x < rep.pixelsWide; x++) {
                NSUInteger p[5];
                [rep getPixel:p atX:x y:y];
                if (!is(p[0] / 255.0, p[1] / 255.0, p[3] / 255.0)) continue;
                left = MIN(left, x), right = MAX(right, x), top = MIN(top, y), bottom = MAX(bottom, y);
            }
        }
        return right < 0 ? "nowhere" : shown(NSMakeRect(left / 2.0, top / 2.0, (right + 1 - left) / 2.0, (bottom + 1 - top) / 2.0));
    }
    void picture(bool withFooter = false) const {
        note("picture " + where(drawn(), (NSInteger)(view.bounds.size.height - (withFooter ? 0 : view.footerHeight)) * 2, [](double r, double g, double) { return r > 0.8 && g < 0.4; }));
    }
    // An arrow's shade at the edge says whether it is there and whether the pointer is over it.
    void arrows() const {
        NSBitmapImageRep *rep = drawn();
        const auto shade = [&](NSInteger x) {
            NSUInteger p[5];
            [rep getPixel:p atX:x y:rep.pixelsHigh / 8];
            return p[0] > 240 ? "none" : p[0] > 165 ? "there" : "lit";
        };
        note(std::string("arrows: left ") + shade(1) + ", right " + shade(rep.pixelsWide - 2));
    }
    // Only whether the footer has another look than the last time.
    void footer() {
        NSBitmapImageRep *rep = drawn();
        NSMutableData *now = [NSMutableData data];
        const NSInteger from = (NSInteger)((view.bounds.size.height - view.footerHeight) * 2);
        if (from < rep.pixelsHigh) [now appendBytes:rep.bitmapData + from * rep.bytesPerRow length:(NSUInteger)((rep.pixelsHigh - from) * rep.bytesPerRow)];
        note("footer " + number(view.footerHeight) + " high, state " + std::to_string(view.footerState) + ", " + jl::str(view.footerMessage) + ", " + std::to_string(view.footerThumbnailCount) + " thumbnails, "
             + (now.length == 0 ? "not there" : [now isEqualToData:look] ? "as before" : "looks different"));
        look = now;
    }
    void tick() const {
        const size_t before = lines.size();
        act("the dots move");
        g_waiting = true;
        waitFor("the dots", [&] { return lines.size() > before + 1; });
        g_waiting = false;
    }

    StoryWindow *const window;
    RootStory *const told;
    WatchedView *view = nil;
    NSData *look = nil;
};

#pragma mark - Classic

void testPicture() {
    section("the picture");
    const Root r({300, 200});
    act("none");
    r.picture();
    const auto show = [&](const char *name, NSSize size) {
        act(name);
        r.view.image = filled([NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1], size);
        r.picture();
    };
    show("wide", {120, 40});
    show("tall", {40, 80});
    show("as the view", {30, 20});
    act("square");
    r.view.isSquare = YES;
    show("wide", {120, 40});
    show("tall", {40, 80});
    act("over the footer");
    r.view.footer.showError("no");
    r.picture();
    act("not square");
    r.view.isSquare = NO;
    r.picture();
    act("an empty picture");
    r.view.image = [[NSImage alloc] initWithSize:NSZeroSize];
    r.picture();
    act("none, with a type");
    r.view.image = nil;
    r.view.artworkTypeName = @"Back Cover";
    r.picture();
}

void testArrows() {
    section("arrows");
    const Root r({300, 200});
    act("nothing to step to");
    r.enter();
    r.toThePress(5, 50);
    r.arrows();
    act("both");
    r.view.canNavigatePrevious = YES;
    r.view.canNavigateNext = YES;
    r.arrows();
    r.toThePress(5, 50);
    r.arrows();
    r.toThePress(39.5, 199);
    r.toThePress(40, 50);
    r.arrows();
    r.toThePress(260, 50);
    r.toThePress(260.5, 50);
    r.arrows();
    r.leave();
    r.arrows();
    r.press(5, 50);
    r.press(295, 50);
    r.enter();
    r.arrows();
    act("only on");
    r.view.canNavigatePrevious = NO;
    r.toThePress(5, 50);
    r.toThePress(295, 50);
    act("none left, under the pointer");
    r.view.canNavigateNext = NO;
    r.press(295, 50);
    r.view.canNavigateNext = YES;
    r.arrows();
    act("with the footer");
    r.view.footer.showError("no");
    r.move(150, 50);
    r.move(295, 50);
    r.press(295, 190);
    act("a right click");
    [r.view rightMouseDown:r.at(12, 34)];
}

#pragma mark - Hero

void testHero() {
    section("under the Hero view");
    const Root r({300, 200});
    r.view.canNavigatePrevious = r.view.canNavigateNext = YES;
    r.enter();
    r.move(5, 50);
    act("hero");
    NSView *hero = [[NSView alloc] initWithFrame:NSZeroRect];
    r.view.heroMode = YES;
    r.view.heroView = hero;
    note("hero at " + shown(hero.frame));
    r.arrows();
    r.press(5, 50);
    act("arrows are refused");
    r.view.canNavigatePrevious = r.view.canNavigateNext = YES;
    note(r.view.canNavigatePrevious || r.view.canNavigateNext ? "arrows" : "no arrows");
    act("the footer opens");
    r.view.footer.showError("no");
    note("hero at " + shown(hero.frame));
    act("smaller");
    r.view.frameSize = NSMakeSize(200, 150);
    [r.view layoutSubtreeIfNeeded];
    note("hero at " + shown(hero.frame));
    act("lower than the footer");
    r.view.frameSize = NSMakeSize(200, 60);
    [r.view layoutSubtreeIfNeeded];
    note("hero at " + shown(hero.frame));
    r.view.frameSize = NSMakeSize(300, 200);
    act("the footer closes");
    r.view.footer.hide();
    note("hero at " + shown(hero.frame));
    r.leave();
    r.enter();
    act("classic again, with the pointer inside");
    r.view.heroView = nil;
    r.view.heroMode = NO;
    note(hero.superview ? "the hero is still there" : "the hero is gone");
    r.view.canNavigatePrevious = r.view.canNavigateNext = YES;
    r.toThePress(5, 50);
    r.arrows();
    r.enter();
    r.arrows();
}

#pragma mark - Footer

void testSearch() {
    section("a search");
    Root r({300, 200});
    r.footer();
    act("starts");
    r.view.footer.searching("Starting search...");
    r.footer();
    act("goes on: seen when the dots move");
    r.view.footer.searching("Searching");
    r.footer();
    for (int i = 0; i < 5; i++) {
        r.tick();
        r.footer();
    }

    const NSSize word = [@"Cancel" sizeWithAttributes:@{NSFontAttributeName : [NSFont systemFontOfSize:10]}];
    const double left = 150 - word.width / 2 - 6, right = 150 + word.width / 2 + 6, top = 170 - word.height / 2 - 4, bottom = 170 + word.height / 2 + 4;
    act("Cancel");
    const std::pair<const char *, NSPoint> places[] = {
        {"the middle", {150, 170}}, {"the left edge", {left + 0.25, 170}}, {"left of it", {left - 0.25, 170}}, {"right of it", {right + 0.25, 170}}, {"the right edge", {right - 0.25, 170}},
        {"the top", {150, top + 0.25}}, {"above", {150, top - 0.25}}, {"the bottom", {150, bottom - 0.25}}, {"below", {150, bottom + 0.25}}};
    for (const auto &[name, place] : places) {
        act(name);
        [r.view mouseMoved:r.at(place.x, place.y)];
        [r.view mouseDown:r.at(place.x, place.y)];
    }
    act("and away");
    [r.view mouseMoved:r.at(150, 170)];
    [r.view mouseMoved:r.at(150, 30)];

    act("off the window: the dots stop");
    [r.view removeFromSuperview];
    const size_t before = lines.size();
    g_waiting = true;
    turnFor(0.9);
    if (lines.size() == before) note("they do");
    [r.window.contentView addSubview:r.view];
    turnFor(0.9);
    g_waiting = false;
    act("back: only the next word starts them");
    r.view.footer.searching("Searching");
    r.tick();
    act("hidden");
    r.view.footer.hide();
    r.footer();
    r.press(150, 170);
    act("hidden again");
    r.view.footer.hide();
}

void testThumbnails() {
    section("thumbnails");
    Root r({300, 200});
    NSImage *red = filled([NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1], {40, 20}), *tall = filled([NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1], {20, 40});
    act("one");
    showThumbnails(r.view, @[ red ], {"Front"});
    r.picture(true);
    r.footer();
    act("three, two of them with a type");
    showThumbnails(r.view, @[ red, tall, red ], {"Back", "Booklet"});
    r.picture(true);
    r.footer();
    // 48 wide, 8 apart: 70 to 118, 126 to 174, 182 to 230; from 142 to 190 down
    for (const NSPoint p : {NSMakePoint(70, 142), NSMakePoint(117.5, 189.5), NSMakePoint(118, 150), NSMakePoint(126, 150), NSMakePoint(229.5, 150), NSMakePoint(230, 150), NSMakePoint(80, 141.5), NSMakePoint(80, 190),
                            NSMakePoint(80, 119)}) {
        r.toThePress(p.x, p.y);
        r.footer();
    }
    act("over the second, and then out");
    r.move(150, 150);
    r.footer();
    r.leave();
    r.footer();
    act("one more comes");
    showThumbnails(r.view, @[ red, tall, red, tall ]);
    r.footer();
    act("seven: wider than the view");
    showThumbnails(r.view, @[ red, red, red, red, red, red, red ]);
    r.toThePress(0, 150);
    r.toThePress(299, 150);
    act("none");
    showThumbnails(r.view, @[]);
    r.footer();
    r.press(150, 150);
    act("a word of the search takes them away");
    showThumbnails(r.view, @[ red ]);
    r.view.footer.searching("1 images found");
    r.footer();
    r.tick();
    r.footer();
    act("an error");
    r.view.footer.showError("Went wrong");
    r.footer();
    r.press(150, 170);
    act("the same error again");
    r.view.footer.showError("Went wrong");
    r.footer();
    act("another");
    r.view.footer.showError("Went wrong again");
    r.footer();
    act("over a thumbnail, hidden, and there again");
    showThumbnails(r.view, @[ red ]);
    r.move(150, 150);
    r.view.footer.hide();
    showThumbnails(r.view, @[ red ]);
    r.footer();
}

void testParts() {
    section("only what is asked for is drawn");
    const Root r({300, 200});
    r.view.image = filled([NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1], {30, 20});
    r.view.footer.showError("no");
    for (const NSRect part : {NSMakeRect(0, 120, 300, 80), NSMakeRect(0, 0, 300, 120)}) {
        act("part " + shown(part));
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:600 pixelsHigh:400 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                    colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = r.view.bounds.size;
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        CGContextTranslateCTM(context.CGContext, 0, 200);
        CGContextScaleCTM(context.CGContext, 1, -1);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context.CGContext flipped:YES];
        [r.view.effectiveAppearance performAsCurrentDrawingAppearance:^{ [r.view drawRect:part]; }];
        [NSGraphicsContext restoreGraphicsState];
        note("picture " + Root::where(rep, 240, [](double red, double green, double) { return red > 0.8 && green < 0.4; }));
        note("the line, which lets through what is behind " + Root::where(rep, 400, [](double, double, double alpha) { return alpha > 0.05 && alpha < 0.5; }));
    }
}

// Not in the story, which was recorded before it.
void testVisibility() {
    TEST_CONTEXT("visibility");
    VisibilityStory *told = [[VisibilityStory alloc] init];
    AlbumArtView *view = [[AlbumArtView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    view.delegate = told;
    NSView *around = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    [around addSubview:view];
    CHECK_FALSE(view.showable, "without a window");
    StoryWindow *window = StoryMakeWindow(NSMakeSize(100, 100));
    [window.contentView addSubview:around];
    CHECK_TRUE(view.showable, "in a window");
    CHECK_EQ(told.changes, 1, "told of the window");
    around.hidden = YES;
    CHECK_FALSE(view.showable, "in a hidden view");
    CHECK_EQ(told.changes, 2, "told of the hiding");
    around.hidden = NO;
    CHECK_TRUE(view.showable, "shown again");
    CHECK_EQ(told.changes, 3, "told of the showing");
    [around removeFromSuperview];
    CHECK_FALSE(view.showable, "out of the window");
    CHECK_EQ(told.changes, 4, "told of the leaving");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        void (*const tests[])() = {testPicture, testArrows, testHero, testSearch, testThumbnails, testParts};
        for (const auto test : tests) @autoreleasepool { test(); }
        compare(__FILE__, @"album-art-view.txt");
        testVisibility();
    }
    return test_summary("AlbumArtViewTests");
}
