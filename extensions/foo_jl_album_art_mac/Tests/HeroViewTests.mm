//
//  HeroViewTests.mm
//  foo_jl_album_art_mac
//
//  The Hero view from the outside: what it lays out and in which colours, its
//  fades, arrows, dots, keys, scrolls and swipes, what lets the slideshow run,
//  and what it tells its delegate. The whole must be Reference/hero-view.txt,
//  which was recorded from the view as it was before its rules moved to core.
//

#include "ViewStory.h"
#include "../src/UI/AlbumArtHeroView.mm"

#import <objc/runtime.h>

using namespace story;

static BOOL g_contrast = NO, g_reduceMotion = NO;

@interface HeroStory : NSObject <AlbumArtHeroViewDelegate>
@property (nonatomic) int ticks;
@property (nonatomic) CFAbsoluteTime lastTick;
@end
@implementation HeroStory
- (NSMenu *)heroViewMenu {
    note("asks for the menu");
    return [[NSMenu alloc] initWithTitle:@"m"];
}
- (void)heroViewStep:(NSInteger)delta { note("step " + std::to_string(delta)); }
- (void)heroViewShowIndex:(NSUInteger)index { note("page " + std::to_string(index)); }
- (void)heroViewSlideshowTick {
    self.ticks++;
    self.lastTick = CFAbsoluteTimeGetCurrent();
}
- (void)heroViewVisibilityChanged { note("visibility changed"); }
@end

namespace {

jl::palette::Palette palette() {
    jl::palette::Palette p;
    p.valid = p.vivid = true;
    p.dark.base = {0.1, 0.05, 0.2};
    p.dark.text = {0.95, 0.96, 0.97};
    p.dark.secondaryText = {0.7, 0.71, 0.72};
    p.light.base = {0.9, 0.95, 0.85};
    p.light.text = {0.11, 0.12, 0.13};
    p.light.secondaryText = {0.31, 0.32, 0.33};
    return p;
}

CGImageRef newImage(size_t w, size_t h) {
    CGColorSpaceRef srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(nullptr, w, h, 8, 0, srgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(srgb);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}
AlbumArtHeroImage *cover(size_t w, size_t h) {
    CGImageRef image = newImage(w, h);
    AlbumArtHeroImage *out = [[AlbumArtHeroImage alloc] initWithImage:image];
    CGImageRelease(image);
    return out;
}
AlbumArtHeroArt *art() {
    CGImageRef dark = newImage(3, 3), light = newImage(4, 4);
    AlbumArtHeroArt *out = [[AlbumArtHeroArt alloc] initWithPalette:palette() backdropDark:dark backdropLight:light];
    CGImageRelease(dark);
    CGImageRelease(light);
    return out;
}

// By its numbers, or the system's name for it
std::string shown(NSColor *colour) {
    if (!colour) return "none";
    if (colour.type == NSColorTypeCatalog) return jl::str(colour.colorNameComponent);
    NSColor *c = [colour colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return number(c.redComponent) + "," + number(c.greenComponent) + "," + number(c.blueComponent) + "," + number(c.alphaComponent);
}
// A layer's colour, which a system colour gives for the view's appearance
std::string shown(CGColorRef colour, NSView *view) {
    if (!colour) return "none";
    for (NSColor *system in @[ NSColor.controlBackgroundColor, NSColor.quaternaryLabelColor ]) {
        __block BOOL same = NO;
        [view.effectiveAppearance performAsCurrentDrawingAppearance:^{ same = CGColorEqualToColor(system.CGColor, colour); }];
        if (same) return shown(system);
    }
    return shown([NSColor colorWithCGColor:colour]);
}

class Hero {
public:
    explicit Hero(NSSize size) : window(StoryMakeWindow(size)), told([HeroStory new]) {
        view = [[AlbumArtHeroView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
        view.delegate = told;
        [window.contentView addSubview:view];
    }
    ~Hero() {
        view.delegate = nil;
        [view stopSlideshow];
        [view removeFromSuperview];
    }
    template <class T> T *part(NSString *name) const { return [view valueForKey:name]; }

    void showThree() const {
        [view setTitle:@"Song" artist:@"Band" album:@"Record"];
        [view setPageNames:@[ @"Front Cover", @"Back Cover", @"Disc" ] current:0];
        [view showArt:art() cover:cover(40, 40) transition:AlbumArtHeroTransitionNone];
    }
    void resize(NSSize size) const {
        act("size " + number(size.width) + "x" + number(size.height));
        view.frameSize = size;
        write();
    }
    void fades() const {
        const std::pair<const char *, CALayer *> layers[] = {{"everything", part<NSView>(@"_background").layer}, {"cover", part<CALayer>(@"_coverLayer")}, {"shadow", part<CALayer>(@"_shadowLayer")}};
        bool any = false;
        for (const auto &[name, layer] : layers) {
            CAAnimation *fade = [layer animationForKey:kCATransition];
            if (!fade) continue;
            any = true;
            note("fades " + std::string(name) + " for " + number(fade.duration));
            [layer removeAllAnimations];
        }
        if (!any) note("no fade");
    }
    void write() const {
        [view layoutSubtreeIfNeeded];
        CALayer *cover = part<CALayer>(@"_coverLayer"), *shadow = part<CALayer>(@"_shadowLayer"), *empty = part<CALayer>(@"_placeholderLayer");
        CALayer *base = part<CALayer>(@"_baseLayer"), *backdrop = part<CALayer>(@"_backdropLayer"), *symbol = part<CALayer>(@"_symbolLayer");
        note("base " + story::shown(base.frame) + " " + ::shown(base.backgroundColor, view));
        note("backdrop " + story::shown(backdrop.frame) + (backdrop.hidden ? " hidden" : " " + std::to_string(CGImageGetWidth((__bridge CGImageRef)backdrop.contents))));
        note("cover " + story::shown(cover.frame) + (cover.hidden ? " hidden" : " " + std::to_string(CGImageGetWidth((__bridge CGImageRef)cover.contents))) + ", radius " + number(cover.cornerRadius)
             + ", line " + number(cover.borderWidth) + " " + ::shown([NSColor colorWithCGColor:cover.borderColor]));
        note("shadow " + std::string(shadow.hidden ? "hidden " : "") + story::shown(CGPathGetBoundingBox(shadow.shadowPath)) + ", radius " + number(shadow.shadowRadius) + ", down "
             + number(std::fabs(shadow.shadowOffset.height)) + ", " + number(shadow.shadowOpacity));
        if (!empty.hidden) {
            note("placeholder " + story::shown(empty.frame) + " " + ::shown(empty.backgroundColor, view) + ", radius " + number(empty.cornerRadius) + ", symbol " + story::shown(symbol.frame)
                 + (symbol.contents ? "" : " empty"));
        }
        for (NSString *name in @[ @"_titleLabel", @"_artistLabel", @"_albumLabel" ]) {
            NSTextField *label = part<NSTextField>(name);
            const std::string what = jl::str(name).substr(1) + " \"" + jl::str(label.stringValue) + "\" ";
            if (label.hidden) {
                note(what + "hidden, " + ::shown(label.textColor));
                continue;
            }
            const double weight = [[label.font.fontDescriptor objectForKey:NSFontTraitsAttribute][NSFontWeightTrait] doubleValue];
            note(what + story::shown(label.frame) + ", " + number(label.font.pointSize) + " pt weight " + number(weight) + ", " + std::to_string(label.maximumNumberOfLines) + " lines"
                 + (label.cell.wraps ? " wrapped" : "") + (label.alignment == NSTextAlignmentLeft ? ", left, " : label.alignment == NSTextAlignmentCenter ? ", centred, " : ", ?, ") + ::shown(label.textColor));
        }
        NSView *dots = part<NSView>(@"_dotsView");
        note(dots.hidden ? "no dots" : "dots " + story::shown(dots.frame));
        for (AlbumArtHeroDotButton *dot in part<NSArray>(@"_dots")) {
            note("  dot " + story::shown(dot.frame) + (dot.current ? " current" : "") + ", " + jl::str(dot.accessibilityLabel) + ", " + jl::str(dot.accessibilityValue) + ", " + ::shown(dot.dotColor));
        }
        arrows();
        note("ring " + story::shown(view.focusRingMaskBounds));
        note(std::string(view.hasArt ? "art" : "no art") + (view.showsTrack ? ", a track" : ", no track") + (view.showable ? ", showable" : ", not showable"));
    }
    void arrows() const {
        for (NSString *name in @[ @"_previousButton", @"_nextButton" ]) {
            NSButton *button = part<NSButton>(name);
            note("arrow " + jl::str(button.accessibilityLabel) + " " + story::shown(button.frame) + (button.hidden ? " hidden" : "") + " alpha " + number(button.alphaValue));
        }
    }
    void pointer(bool over) const {
        StoryEvent *event = [StoryEvent new];
        event.storyArea = part<NSTrackingArea>(@"_coverTracking");
        if (over) [view mouseEntered:event];
        else [view mouseExited:event];
    }
    void gate() const { note(view.slideshowGateOpen ? "the slideshow may run" : "the slideshow may not run"); }

    StoryWindow *const window;
    HeroStory *const told;
    AlbumArtHeroView *view = nil;
};

#pragma mark - What is shown

void testLayouts() {
    section("sizes");
    const Hero h({440, 560});
    h.showThree();
    h.write();
    for (const NSSize size : {NSMakeSize(220, 300), NSMakeSize(1100, 640), NSMakeSize(480, 100), NSMakeSize(480, 60), NSMakeSize(100, 100), NSMakeSize(0, 0), NSMakeSize(560, 400)}) h.resize(size);

    section("a wide picture, a tall one, and text");
    act("wide");
    [h.view showCover:cover(80, 40) transition:AlbumArtHeroTransitionNone];
    h.write();
    act("tall, with another palette's track");
    [h.view showArt:art() cover:cover(20, 40) transition:AlbumArtHeroTransitionNone];
    h.write();
    h.resize({1100, 640});
    act("a title that needs two lines");
    NSString *longTitle = [@"" stringByPaddingToLength:300 withString:@"Long title " startingAtIndex:0];
    [h.view setTitle:longTitle artist:@"Band" album:@""];
    h.write();
    h.resize({440, 560});
    act("no title, then no text");
    [h.view setTitle:nil artist:@"Band" album:nil];
    h.write();
    [h.view setTitle:@"" artist:nil album:nil];
    h.write();
}

void testWithoutArt() {
    section("nothing yet");
    const Hero h({440, 560});
    h.write();
    act("a cover without a track's art");
    [h.view showCover:cover(40, 40) transition:AlbumArtHeroTransitionStep];
    h.fades();
    h.write();
    act("a track without a picture");
    [h.view setTitle:@"Song" artist:@"Band" album:@"Record"];
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionTrack];
    h.fades();
    h.write();
    act("in the shell");
    h.view.inShellSlot = YES;
    h.write();
    act("with pictures");
    h.showThree();
    h.write();
    act("art without a cover");
    [h.view showArt:art() cover:nil transition:AlbumArtHeroTransitionNone];
    h.write();
    act("pictures, then a stop");
    h.showThree();
    [h.view showNoTrackWithTransition:AlbumArtHeroTransitionTrack];
    h.fades();
    h.write();
    act("pages without art");
    [h.view setPageNames:@[ @"Front Cover", @"Back Cover" ] current:1];
    h.write();
}

void testAppearance() {
    section("dark");
    const Hero h({440, 560});
    h.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    act("no track");
    h.write();
    act("pictures");
    h.showThree();
    h.write();
    act("more contrast");
    g_contrast = YES;
    [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:NSWorkspace.sharedWorkspace];
    h.write();
    act("light");
    h.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    turnFor(0.05);
    h.write();
    g_contrast = NO;
}

void testPages() {
    section("pages");
    const Hero h({440, 560});
    h.showThree();
    act("the third");
    [h.view setPageNames:@[ @"Front Cover", @"Back Cover", @"Disc" ] current:2];
    h.write();
    act("clicks on the dots");
    for (NSButton *dot in h.part<NSArray>(@"_dots")) [NSApp sendAction:dot.action to:dot.target from:dot];
    act("two are left");
    [h.view setPageNames:@[ @"Back Cover", @"Disc" ] current:0];
    h.write();
    act("one is left");
    [h.view setPageNames:@[ @"Disc" ] current:0];
    h.write();
    act("none");
    [h.view setPageNames:@[] current:0];
    h.write();
}

void testFades() {
    section("fades");
    const Hero h({440, 560});
    h.showThree();
    for (const auto transition : {AlbumArtHeroTransitionNone, AlbumArtHeroTransitionTrack, AlbumArtHeroTransitionStep, AlbumArtHeroTransitionSlideshow}) {
        act("transition " + std::to_string(transition));
        [h.view showCover:cover(40, 40) transition:transition];
        h.fades();
    }
    act("with reduced motion");
    g_reduceMotion = YES;
    [h.view showCover:cover(40, 40) transition:AlbumArtHeroTransitionStep];
    h.fades();
    [h.view showArt:art() cover:cover(40, 40) transition:AlbumArtHeroTransitionTrack];
    h.fades();
    g_reduceMotion = NO;
}

#pragma mark - Pointer, keys, gestures

void testArrows() {
    section("arrows");
    const Hero h({440, 560});
    h.showThree();
    [h.view layoutSubtreeIfNeeded];
    NSButton *previous = h.part<NSButton>(@"_previousButton");
    act("the pointer comes");
    h.pointer(true);
    note(previous.hidden ? "hidden" : "there");
    act("and goes");
    h.pointer(false);
    note(previous.hidden ? "hidden" : "still there");
    waitFor("the arrows to go", [&] { return previous.hidden; });
    h.arrows();
    act("clicks");
    for (NSString *name in @[ @"_previousButton", @"_nextButton" ]) {
        NSButton *button = h.part<NSButton>(name);
        [NSApp sendAction:button.action to:button.target from:button];
    }
    g_reduceMotion = YES;
    act("with reduced motion");
    h.pointer(true);
    h.arrows();
    h.pointer(false);
    h.arrows();
    act("one picture");
    [h.view setPageNames:@[ @"Disc" ] current:0];
    [h.view layoutSubtreeIfNeeded];
    h.pointer(true);
    h.arrows();
    act("for the renders");
    h.showThree();
    [h.view setPointerOverCoverForReview:YES];
    h.arrows();
    act("no art");
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    h.arrows();
    g_reduceMotion = NO;
}

void testKeys() {
    section("keys");
    const Hero h({440, 560});
    const auto press = [&](const char *name, unichar c, NSEventModifierFlags modifiers) {
        act(name);
        StoryEvent *event = [StoryEvent new];
        event.storyType = NSEventTypeKeyDown;
        event.storyCharacters = c ? [NSString stringWithCharacters:&c length:1] : @"";
        event.storyModifiers = modifiers;
        [h.view keyDown:event];
    };
    press("left", NSLeftArrowFunctionKey, 0);
    press("right", NSRightArrowFunctionKey, 0);
    press("left as a keyboard sends it", NSLeftArrowFunctionKey, NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
    press("right with caps lock", NSRightArrowFunctionKey, NSEventModifierFlagCapsLock);
    press("left with shift", NSLeftArrowFunctionKey, NSEventModifierFlagShift);
    press("left with control", NSLeftArrowFunctionKey, NSEventModifierFlagControl);
    press("right with option", NSRightArrowFunctionKey, NSEventModifierFlagOption);
    press("right with command", NSRightArrowFunctionKey, NSEventModifierFlagCommand);
    press("up", NSUpArrowFunctionKey, 0);
    press("space", ' ', 0);
    press("a dead key", 0, 0);
}

void testScrolls() {
    section("a wheel");
    const Hero h({440, 560});
    NSTimeInterval now = 100;
    const auto wheel = [&](double x, double y, double after) {
        now += after;
        act("wheel " + number(x) + " " + number(y) + " after " + number(after));
        StoryEvent *event = [StoryEvent new];
        event.storyX = x;
        event.storyY = y;
        event.storyTime = now;
        [h.view scrollWheel:event];
    };
    wheel(0, 3, 0);
    wheel(1, 0, 0);
    wheel(1, 0, 0.25);
    wheel(1, 0, 0.125);
    wheel(-1, 0, 0.125);
    wheel(-2, 1, 0.5);
    wheel(2, 2, 0.5);
    wheel(0, 0, 0.5);

    const auto pad = [&](double x, double y, NSEventPhase phase, NSEventPhase momentum = NSEventPhaseNone) {
        act("pad " + number(x) + " " + number(y) + " phase " + std::to_string(phase) + (momentum ? " momentum" : ""));
        StoryEvent *event = [StoryEvent new];
        event.storyPrecise = YES;
        event.storyX = x;
        event.storyY = y;
        event.storyPhase = phase;
        event.storyMomentum = momentum;
        [h.view scrollWheel:event];
    };
    const NSEventPhase began = NSEventPhaseBegan, changed = NSEventPhaseChanged, ended = NSEventPhaseEnded;
    section("sideways: one step");
    pad(0, 0, NSEventPhaseMayBegin);
    pad(0, 0, began);
    pad(-20, 0, changed);
    pad(-19, 1, changed);
    pad(-1, 0, changed);
    pad(-90, 0, changed);
    pad(0, 0, ended);
    pad(-50, 0, NSEventPhaseNone, began);
    section("the other way");
    pad(3, 0, began);
    pad(37, 26, changed);
    pad(0, 1, changed);
    pad(1, 0, changed);
    pad(0, 0, ended);
    section("too steep, then flat enough");
    pad(1, 0, began);
    pad(40, 28, changed);
    pad(3, 0, changed);
    pad(0, 0, NSEventPhaseCancelled);
    section("up and down: passed on to its end");
    pad(0, 2, began);
    pad(0, 1, changed);
    pad(80, 0, changed);
    pad(0, 0, ended);
    pad(0, 9, NSEventPhaseNone, changed);
    pad(90, 0, NSEventPhaseNone, changed);
    pad(-50, 0, began);
    section("after a step it doesn't turn");
    pad(50, 0, began);
    pad(0, 90, changed);
    pad(0, 0, ended);

    section("swipes");
    for (const double x : {1.0, -1.0, 0.0}) {
        act("swipe " + number(x));
        StoryEvent *event = [StoryEvent new];
        event.storyX = x;
        [h.view swipeWithEvent:event];
    }
}

void testMenu() {
    section("the menu");
    const Hero h({440, 560});
    h.showThree();
    h.window.storyVisible = h.view.slideshowEnabled = YES;
    h.gate();
    StoryEvent *event = [StoryEvent new];
    act("a click");
    event.storyType = NSEventTypeLeftMouseDown;
    [h.view mouseDown:event];
    act("the menu opens");
    NSMenu *menu = [h.view menuForEvent:event];
    note(menu.delegate == h.view ? "the view hears of it" : "the view doesn't hear of it");
    [h.view menuWillOpen:menu];
    h.gate();
    act("and closes");
    [h.view menuDidClose:menu];
    h.gate();
}

#pragma mark - Slideshow

void testGate() {
    section("what lets the slideshow run");
    const Hero h({440, 560});
    h.gate();
    act("all of it");
    h.showThree();
    h.window.storyVisible = h.view.slideshowEnabled = YES;
    h.gate();
    const auto without = [&](const char *what, const std::function<void(bool)> &set) {
        act(what);
        set(false);
        h.gate();
        set(true);
        h.gate();
    };
    without("setting off", [&](bool on) { h.view.slideshowEnabled = on; });
    without("window covered", [&](bool on) { h.window.storyVisible = on; });
    without("footer open", [&](bool on) { h.view.footerIdle = on; });
    without("another menu", [&](bool on) { h.view.externalMenuOpen = !on; });
    without("a sheet", [&](bool on) { h.window.storySheet = on ? nil : [[NSWindow alloc] init]; });
    without("pointer over the cover", [&](bool on) { h.pointer(!on); });
    without("hidden", [&](bool on) { h.view.hidden = !on; });
    without("its parent hidden", [&](bool on) { h.window.contentView.hidden = !on; });
    without("no window", [&](bool on) {
        if (on) [h.window.contentView addSubview:h.view];
        else [h.view removeFromSuperview];
    });
    act("one picture");
    [h.view setPageNames:@[ @"Disc" ] current:0];
    h.gate();
    act("two pages, but no art");
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    [h.view setPageNames:@[ @"Front Cover", @"Disc" ] current:0];
    h.gate();
}

// The timer. Only waits that a slow machine can't break: for a tick, and for none.
void testTimer() {
    TEST_CONTEXT("timer");
    const Hero h({440, 560});
    h.showThree();
    CHECK_TRUE(h.view.slideshowInterval == 10, "ten seconds at first");
    h.view.slideshowInterval = 0.2;                                // no less than a second
    h.window.storyVisible = YES;                                   // says nothing by itself, the setting does
    h.view.slideshowEnabled = YES;
    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    waitFor("a tick", [&] { return h.told.ticks > 0; });
    CHECK_TRUE(h.told.lastTick - start > 0.95, "a full second");
    waitFor("the next tick", [&] { return h.told.ticks > 1; });

    // Starting again takes the full time
    turnFor(0.5);
    int before = h.told.ticks;
    CFAbsoluteTime again = CFAbsoluteTimeGetCurrent();
    [h.view restartSlideshow];
    waitFor("a tick after a restart", [&] { return h.told.ticks > before; });
    CHECK_TRUE(h.told.lastTick - again > 0.95, "a full second after a restart");

    // Closing the gate ends it, and opening it takes the full time
    before = h.told.ticks;
    h.view.footerIdle = NO;
    turnFor(1.4);
    CHECK_EQ(h.told.ticks, before, "none while the gate is closed");
    again = CFAbsoluteTimeGetCurrent();
    h.view.footerIdle = YES;
    waitFor("a tick once the gate is open", [&] { return h.told.ticks > before; });
    CHECK_TRUE(h.told.lastTick - again > 0.95, "a full second from the opening");

    // The window is covered without a word: found out when the time has come
    before = h.told.ticks;
    h.window.storyVisible = NO;
    turnFor(1.4);
    CHECK_EQ(h.told.ticks, before, "none under a covered window");
    h.window.storyVisible = YES;
    turnFor(1.4);
    CHECK_EQ(h.told.ticks, before, "nor when it is uncovered without a word");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidChangeOcclusionStateNotification object:h.window];
    waitFor("a tick after the window's word", [&] { return h.told.ticks > before; });

    // Another interval counts from now; the same one changes nothing
    before = h.told.ticks;
    h.view.slideshowInterval = 100;
    turnFor(1.4);
    CHECK_EQ(h.told.ticks, before, "a hundred seconds");
    h.view.slideshowInterval = 1;
    waitFor("a tick", [&] { return h.told.ticks > before; });

    [h.view stopSlideshow];
    before = h.told.ticks;
    h.view.footerIdle = YES;
    [h.view restartSlideshow];
    turnFor(1.4);
    CHECK_EQ(h.told.ticks, before, "none after the stop");
    CHECK_FALSE(h.view.slideshowEnabled, "off after the stop");
}

// Not in the story, which was recorded before it.
void testNotice() {
    TEST_CONTEXT("the drive isn't available");
    const Hero h({300, 300});
    NSTextField *notice = h.part<NSTextField>(@"_noticeLabel");
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    [h.view layoutSubtreeIfNeeded];
    CHECK_TRUE(notice.hidden, "without a reason");
    h.view.driveMissing = YES;
    CHECK_FALSE(notice.hidden, "said");
    CHECK_STR_EQ(notice.stringValue, @"Drive not available", "its words");
    CHECK_TRUE(NSContainsRect(h.part<CALayer>(@"_placeholderLayer").frame, notice.frame), "in the placeholder");
    CHECK_TRUE(notice.intrinsicContentSize.width <= NSWidth(notice.frame), "in full");
    [h.view showArt:art() cover:cover(40, 40) transition:AlbumArtHeroTransitionNone];
    CHECK_TRUE(notice.hidden, "not over a cover");
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    h.view.driveMissing = NO;
    CHECK_TRUE(notice.hidden, "no longer");
}

void testSpoken() {
    TEST_CONTEXT("for VoiceOver");
    const Hero h({300, 400});
    NSView *const picture = h.part<NSView>(@"_background");
    CHECK_FALSE(picture.isAccessibilityElement, "no track");
    [h.view showArt:art() cover:cover(40, 40) transition:AlbumArtHeroTransitionNone];
    [h.view setPageNames:@[ @"Front Cover", @"Disc" ] current:1];
    [h.view layoutSubtreeIfNeeded];
    CHECK_TRUE(picture.isAccessibilityElement, "the cover");
    CHECK_STR_EQ(picture.accessibilityRole, NSAccessibilityImageRole, "an image");
    CHECK_STR_EQ(picture.accessibilityLabel, @"Disc", "which one");
    CHECK_TRUE(NSEqualSizes(picture.accessibilityFrame.size, h.part<CALayer>(@"_coverLayer").frame.size), "its size, not the view's");
    CHECK_TRUE([h.view.accessibilityChildren containsObject:picture], "VoiceOver gets there");
    [h.view showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    CHECK_STR_EQ(picture.accessibilityLabel, @"No Artwork", "a track without");
    h.view.driveMissing = YES;
    CHECK_FALSE(picture.isAccessibilityElement, "the notice says it");
}

void setAnswer(Class c, SEL what, const BOOL *answer) {
    class_replaceMethod(c, what, imp_implementationWithBlock(^BOOL(id) { return *answer; }), "c@:");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        setAnswer(NSWorkspace.class, @selector(accessibilityDisplayShouldIncreaseContrast), &g_contrast);
        setAnswer(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion), &g_reduceMotion);
        void (*const tests[])() = {testLayouts, testWithoutArt, testAppearance, testPages, testFades, testArrows, testKeys, testScrolls, testMenu, testGate, testTimer};
        for (const auto test : tests) @autoreleasepool { test(); }
        compare(__FILE__, @"hero-view.txt");
        testNotice();
        testSpoken();
    }
    return test_summary("HeroViewTests");
}
