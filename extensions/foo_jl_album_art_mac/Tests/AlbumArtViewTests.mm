//
//  AlbumArtViewTests.mm
//  foo_jl_album_art_mac
//
//  The root view from the outside: Classic's picture and arrows, and what the
//  footer leaves of them. What it draws where, which parts it draws again, and
//  what a click means. The whole must be Reference/album-art-view.txt, which
//  was recorded from the view as it was before its rules moved to core. What
//  has changed since was changed in it by hand; it is never recorded again.
//  The footer itself is ResultsBarTests'.
//
//  JL_STORY_PICTURES names a folder for the pictures that it looks at.
//

#pragma clang diagnostic ignored "-Wnullability-completeness"

#include "ViewStory.h"
#include "../src/UI/AlbumArtResultsBar.mm"
#include "../src/UI/AlbumArtRowView.mm"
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
- (NSMenu *)albumArtViewMenu:(AlbumArtView *)view {
    note("menu");
    return nil;
}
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
    StoryWindow *const window;
    RootStory *const told;
    WatchedView *view = nil;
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
    [r.view menuForEvent:r.at(12, 34)];
    act("a click with Control");
    StoryEvent *event = r.at(295, 50);
    event.storyModifiers = NSEventModifierFlagControl;
    [r.view mouseDown:event];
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

#pragma mark - Drawing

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

// Nor these two.
void testShell() {
    TEST_CONTEXT("in the shell");
    const Root r({300, 200});
    r.view.image = filled([NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1], {100, 200});
    const auto alphaBeside = [&] {
        NSUInteger p[5];
        [r.drawn() getPixel:p atX:20 y:200];
        return p[3];
    };
    CHECK_EQ(alphaBeside(), 255u, "its own background");
    r.view.inShellSlot = YES;
    CHECK_EQ(alphaBeside(), 0u, "the shell's shows");
    CHECK_STR_EQ(jl::ns(Root::where(r.drawn(), 400, [](double red, double green, double) { return red > 0.8 && green < 0.4; })), @"100 0 100x200", "the picture");
}

void testSpoken() {
    TEST_CONTEXT("for VoiceOver");
    const Root r({300, 200});
    const auto spoken = [&] {
        NSMutableArray *all = [NSMutableArray array];
        for (id child in r.view.accessibilityChildren) [all addObject:[NSString stringWithFormat:@"%@ %@", [child accessibilityRole], [child accessibilityLabel]]];
        return [all componentsJoinedByString:@"; "];
    };
    r.view.artworkTypeName = @"Front Cover";
    CHECK_STR_EQ(spoken(), @"AXImage Front Cover, No Artwork", "nothing");
    r.view.image = filled(NSColor.redColor, {30, 20});
    r.view.canNavigatePrevious = r.view.canNavigateNext = YES;
    CHECK_STR_EQ(spoken(), @"AXImage Front Cover; AXButton Previous Image; AXButton Next Image", "without the pointer");
    lines.clear();
    [r.view.accessibilityChildren[2] accessibilityPerformPress];
    CHECK_STR_EQ(jl::ns(lines.back()), @"  on", "pressed");
    CHECK_TRUE(NSEqualRects([r.view.accessibilityChildren[2] accessibilityFrameInParentSpace], NSMakeRect(260, 0, 40, 200)), "its place");
    r.view.footer.showError("no");
    CHECK_STR_EQ(spoken(), @"AXImage Front Cover; AXButton Previous Image; AXButton Next Image; AXGroup Cover Search", "with the footer");
    CHECK_TRUE(NSEqualRects([r.view.accessibilityChildren[0] accessibilityFrameInParentSpace], NSMakeRect(0, 80, 300, 120)), "above it");
    r.view.heroMode = YES;
    CHECK_STR_EQ(spoken(), @"AXGroup Cover Search", "the Hero view speaks for itself");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        void (*const tests[])() = {testPicture, testArrows, testHero, testParts};
        for (const auto test : tests) @autoreleasepool { test(); }
        compare(__FILE__, @"album-art-view.txt");
        testVisibility();
        testShell();
        testSpoken();
    }
    return test_summary("AlbumArtViewTests");
}
