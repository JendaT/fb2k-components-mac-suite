//
//  ResultsBarTests.mm
//  foo_jl_album_art_mac
//
//  The bar under the picture (AlbumArtResultsBar.h) in the real root view: its
//  buttons, the scrolling row, the keyboard, what VoiceOver finds, and that its
//  texts fit at 180, 240 and 600 points. What it says when is FooterModelTests'
//  and PanelFooterTests'.
//
//  JL_STORY_PICTURES names a folder for pictures of it, light and dark.
//

#pragma clang diagnostic ignored "-Wnullability-completeness"

#include "ViewStory.h"
#include "../src/UI/AlbumArtResultsBar.mm"
#include "../src/UI/AlbumArtRowView.mm"
#include "../src/UI/AlbumArtView.mm"

using namespace story;

@interface BarStory : NSObject <AlbumArtViewDelegate>
@end
@implementation BarStory
- (void)albumArtView:(AlbumArtView *)view didSelectThumbnailAtIndex:(NSInteger)index { note("thumbnail " + std::to_string(index)); }
- (void)albumArtViewDidRequestCancelSearch:(AlbumArtView *)view {
    note("closed");
    view.footer.hide();
}
@end

// A focusable stand-in for the Hero view
@interface HeroStandIn : NSView
@end
@implementation HeroStandIn
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface WheelEvent : StoryEvent
@property (nonatomic) CGFloat dy;
@end
@implementation WheelEvent
- (CGFloat)scrollingDeltaX { return 0; }
- (CGFloat)scrollingDeltaY { return self.dy; }
- (BOOL)hasPreciseScrollingDeltas { return NO; }
- (NSEventPhase)phase { return NSEventPhaseNone; }
- (NSEventPhase)momentumPhase { return NSEventPhaseNone; }
@end

namespace {

using jl::album_art::AnyPicture;
using jl::album_art::FooterThumbnail;

struct Panel {
    explicit Panel(NSSize size = {300, 200}) : window(StoryMakeWindow(size)), told([BarStory new]) {
        view = [[AlbumArtView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        view.delegate = told;
        [window.contentView addSubview:view];
        bar = [view valueForKey:@"_bar"];
        lines.clear();
    }
    ~Panel() { view.delegate = nil; }
    void show(size_t count) const {
        std::vector<FooterThumbnail> thumbnails;
        const char *const types[] = {"Front", "Back", "Booklet"};
        for (size_t i = 0; i < count; i++) {
            NSImage *image = [NSImage imageWithSize:NSMakeSize(60, i % 3 == 2 ? 30 : 60) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                [[NSColor colorWithHue:i / 10.0 saturation:0.6 brightness:0.8 alpha:1] setFill];
                NSRectFill(rect);
                return YES;
            }];
            thumbnails.push_back({.picture = AnyPicture((__bridge_retained void *)image, CFRelease), .size = jl::size(image.size), .label = types[i % 3], .spoken = "Picture " + std::to_string(i)});
        }
        view.footer.showThumbnails(std::move(thumbnails));
    }
    template <class T> T *part(NSString *name) const { return [bar valueForKey:name]; }
    NSArray<NSButton *> *thumbnails() const { return part<NSArray>(@"_thumbnails"); }
    AlbumArtRowView *strip() const { return part<AlbumArtRowView>(@"_strip"); }
    CGFloat scrolled() const { return NSMinX(strip().contentView.bounds); }
    std::string look() const {
        std::string all;
        for (const std::string &line : lines) all += line;
        lines.clear();
        return all;
    }
    void key(unichar c) const {
        StoryEvent *event = [StoryEvent new];
        event.storyType = NSEventTypeKeyDown;
        event.storyCharacters = [NSString stringWithCharacters:&c length:1];
        [window.firstResponder keyDown:event];
    }
    void picture(NSString *name) const {
        NSString *folder = NSProcessInfo.processInfo.environment[@"JL_STORY_PICTURES"];
        if (!folder) return;
        for (const bool dark : {false, true}) {
            window.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(view.bounds) * 2 pixelsHigh:(NSInteger)NSHeight(view.bounds) * 2 bitsPerSample:8
                                                                       samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            rep.size = view.bounds.size;
            [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"bar-%@-%@.png", name, dark ? @"dark" : @"light"]] atomically:YES];
        }
        window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    }
    StoryWindow *const window;
    BarStory *const told;
    AlbumArtView *view = nil;
    AlbumArtResultsBar *bar = nil;
};

void testButtons() {
    TEST_CONTEXT("buttons");
    const Panel p;
    CHECK_TRUE(p.bar.hidden, "not there at first");
    NSButton *cancel = p.part<NSButton>(@"_cancel"), *close = p.part<NSButton>(@"_close");
    p.view.footer.searching("Searching A");
    CHECK_FALSE(p.bar.hidden, "a search");
    CHECK_FALSE(cancel.hidden || close.hidden, "both buttons");
    CHECK_STR_EQ(close.accessibilityLabel, @"Close", "its name");
    [cancel performClick:nil];
    CHECK_STR_EQ(jl::ns(p.look()), @"  closed", "Cancel");
    CHECK_TRUE(p.bar.hidden, "gone");
    p.view.footer.showError("No");
    CHECK_TRUE(cancel.hidden, "an error has no Cancel");
    [close performClick:nil];
    CHECK_STR_EQ(jl::ns(p.look()), @"  closed", "an error can be closed");
    p.show(3);
    CHECK_EQ(p.thumbnails().count, 3u, "three");
    [p.thumbnails()[1] performClick:nil];
    CHECK_STR_EQ(jl::ns(p.look()), @"  thumbnail 1", "one is picked");
    CHECK_STR_EQ(p.thumbnails()[1].accessibilityLabel, @"Picture 1", "for VoiceOver");
    CHECK_STR_EQ(p.thumbnails()[1].toolTip, @"Picture 1", "for the pointer");
    p.show(2);
    CHECK_EQ(p.strip().documentView.subviews.count, 2u, "one less");
    [close performClick:nil];
    CHECK_STR_EQ(jl::ns(p.look()), @"  closed", "the results too");
}

void testWidths() {
    TEST_CONTEXT("widths");
    NSString *const kLong = @"Cover Art Archive (MusicBrainz) didn't answer in time.";
    for (const int width : {180, 240, 600}) {
        const std::string name = std::to_string(width);
        const auto what = [&](const char *text) { return name + ": " + text; };
        const Panel p({(CGFloat)width, 260});
        NSTextField *message = p.part<NSTextField>(@"_message");
        const auto fits = [&](const char *text) {
            const NSRect frame = message.frame;
            const NSSize needed = [message.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(frame), 1000)];
            CHECK_TRUE(needed.height <= NSHeight(frame) + 0.5, what(text).c_str());
            CHECK_TRUE(NSMinY(frame) >= 0 && NSMaxY(frame) <= NSHeight(p.bar.bounds), what(text).c_str());
            CHECK_FALSE(NSIntersectsRect(frame, p.part<NSButton>(@"_close").frame), what(text).c_str());
        };
        p.view.footer.searching("Searching Cover Art Archive, TIDAL, iTunes, Deezer");
        fits("the search");
        CHECK_TRUE(NSMaxY(p.part<NSButton>(@"_cancel").frame) <= NSHeight(p.bar.bounds), "Cancel is inside");
        p.picture([NSString stringWithFormat:@"search-%d", width]);
        p.view.footer.showError(jl::str(kLong));
        fits("the error");
        p.picture([NSString stringWithFormat:@"error-%d", width]);
        p.show(10);
        p.view.footer.setNote(jl::str(kLong));
        fits("the note");
        CHECK_TRUE(NSMaxY(p.strip().frame) <= NSHeight(p.bar.bounds), "the row is inside");
        CHECK_TRUE(NSMinY(p.strip().frame) >= NSMaxY(message.frame), "under the text");
        CHECK_EQ(NSWidth(p.strip().documentView.frame) > width, width < 568, what("it scrolls").c_str());
        p.picture([NSString stringWithFormat:@"results-%d", width]);
        CHECK_TRUE(NSEqualRects(p.bar.frame, NSMakeRect(0, 260 - p.view.footerHeight, width, p.view.footerHeight)), "at the lower edge");
        [p.view setFrameSize:NSMakeSize(width + 100, 300)];
        [p.view layoutSubtreeIfNeeded];
        CHECK_TRUE(NSEqualRects(p.bar.frame, NSMakeRect(0, 300 - p.view.footerHeight, width + 100, p.view.footerHeight)), "after a resize");
    }
}

// A panel lower than the bar, with a neighbour on each side
void testLowPanel() {
    TEST_CONTEXT("a low panel");
    const Panel p({300, 250});
    p.view.frame = NSMakeRect(0, 100, 300, 50);
    [p.view layoutSubtreeIfNeeded];
    NSView *around = p.window.contentView;
    const auto drawnRows = [&] {                                   // from the top; the neighbours are empty
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:300 pixelsHigh:250 bitsPerSample:8 samplesPerPixel:4
                                                                          hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [around cacheDisplayInRect:around.bounds toBitmapImageRep:rep];
        NSInteger first = -1, last = -1;
        for (NSInteger y = 0; y < 250; y++) {
            for (NSInteger x = 0; x < 300; x++) {
                NSUInteger pixel[5];
                [rep getPixel:pixel atX:x y:y];
                if (pixel[3] == 0) continue;
                if (first < 0) first = y;
                last = y;
                break;
            }
        }
        return std::to_string(first) + " to " + std::to_string(last);
    };
    const auto check = [&](const char *what) {
        CHECK_TRUE(p.view.footerHeight > 50, what);
        CHECK_STR_EQ(jl::ns(drawnRows()), @"100 to 149", what);
        NSButton *close = p.part<NSButton>(@"_close");
        const NSPoint middle = [close convertPoint:NSMakePoint(NSMidX(close.bounds), NSMidY(close.bounds)) toView:around];
        CHECK_TRUE([around hitTest:middle] == close, what);        // "Cancel" may be out of reach; this does the same
    };
    p.view.footer.searching("Searching Cover Art Archive, TIDAL, iTunes, Deezer");
    check("a search");
    p.show(10);
    check("results");
}

void testScrolling() {
    TEST_CONTEXT("scrolling");
    const Panel p;
    p.show(10);
    WheelEvent *event = [WheelEvent new];
    event.dy = -2;
    [p.strip() scrollWheel:event];
    CHECK_EQ(p.scrolled(), 32.0, "a wheel that turns down");
    p.show(10);
    CHECK_EQ(p.scrolled(), 32.0, "stays when more comes");
    event.dy = -100;
    [p.strip() scrollWheel:event];
    CHECK_EQ(p.scrolled(), 268.0, "to the end");
    p.show(6);
    CHECK_EQ(p.scrolled(), 44.0, "fewer");
    p.view.footer.searching("Again");
    p.show(10);
    CHECK_EQ(p.scrolled(), 0.0, "a new search begins at the first");
}

void testKeyboard() {
    TEST_CONTEXT("keyboard");
    const Panel p;
    HeroStandIn *hero = [[HeroStandIn alloc] initWithFrame:NSZeroRect];
    p.view.heroMode = YES;
    p.view.heroView = hero;
    p.show(10);
    CHECK_TRUE(p.thumbnails()[0].canBecomeKeyView, "Tab gets there");
    [p.window makeFirstResponder:p.thumbnails()[0]];
    p.key(NSLeftArrowFunctionKey);
    CHECK_TRUE(p.window.firstResponder == p.thumbnails()[0], "none before it");
    for (int i = 0; i < 9; i++) p.key(NSRightArrowFunctionKey);
    CHECK_TRUE(p.window.firstResponder == p.thumbnails()[9], "to the last");
    CHECK_TRUE(p.scrolled() > 250, "which is scrolled to");
    p.show(10);
    CHECK_TRUE(p.window.firstResponder == p.thumbnails()[9], "still when another picture comes");
    p.key('\r');
    CHECK_STR_EQ(jl::ns(p.look()), @"  thumbnail 9", "Return");
    p.key(' ');
    CHECK_STR_EQ(jl::ns(p.look()), @"  thumbnail 9", "Space");
    p.key(27);
    CHECK_STR_EQ(jl::ns(p.look()), @"  closed", "Escape");
    CHECK_TRUE(p.window.firstResponder == hero, "the focus goes to the Hero view");
    p.show(1);
    p.key(27);
    CHECK_STR_EQ(jl::ns(p.look()), @"  closed", "Escape from there");
    p.key(27);
    CHECK_STR_EQ(jl::ns(p.look()), @"  passed on: a key", "nothing to close");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        void (*const tests[])() = {testButtons, testWidths, testLowPanel, testScrolling, testKeyboard};
        for (const auto test : tests) @autoreleasepool { test(); }
    }
    return test_summary("ResultsBarTests");
}
