//
//  ViewStory.h
//  foo_jl_album_art_mac
//
//  For the tests of the two views: a window that never reaches the screen and
//  says what the test wants, events made up by the test, and a log of what the
//  view does, which must be the same as a recorded one.
//

#pragma once

#import "TestHarness.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include "Bridge.h"
#include "common/Numbers.h"

#include <functional>
#include <string>
#include <vector>

namespace story {

inline std::vector<std::string> lines;
inline void section(const char *name) { lines.push_back(std::string("== ") + name); }
inline void act(const std::string &what) { lines.push_back("- " + what); }
inline void note(const std::string &line) { lines.push_back("  " + line); }

inline std::string number(double v) {
    std::string s = jl::num::fixed(v, 3);
    while (s.ends_with('0')) s.pop_back();
    if (s.ends_with('.')) s.pop_back();
    return s == "-0" ? "0" : s;
}
inline std::string shown(NSRect r) {
    return number(r.origin.x) + " " + number(r.origin.y) + " " + number(r.size.width) + "x" + number(r.size.height);
}

// Until it is so; a test that waits for ever ends.
inline void waitFor(const char *what, const std::function<bool()> &done) {
    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    while (!done()) {
        @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true); }
        if (CFAbsoluteTimeGetCurrent() - start < 60) continue;
        printf("FAIL [%s] waited for ever for %s\n", lines.empty() ? "" : lines.back().c_str(), what);
        exit(1);
    }
}
inline void turnFor(double seconds) {
    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    while (CFAbsoluteTimeGetCurrent() - start < seconds) @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true); }
}

// JL_STORY_LOG names a file to write the log to.
inline void compare(const char *testFile, NSString *reference) {
    NSString *path = [[@(testFile) stringByDeletingLastPathComponent] stringByAppendingPathComponent:[@"Reference" stringByAppendingPathComponent:reference]];
    NSString *made = [[jl::ns(lines) componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    if (NSString *log = NSProcessInfo.processInfo.environment[@"JL_STORY_LOG"]) [made writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSArray<NSString *> *expected = [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"];
    NSArray<NSString *> *got = [made componentsSeparatedByString:@"\n"];
    std::string where;
    for (NSUInteger i = 0; i < MAX(got.count, expected.count); i++) {
        NSString *line = i < got.count ? got[i] : nil, *wanted = i < expected.count ? expected[i] : nil;
        if ([wanted hasPrefix:@"== "]) where = wanted.UTF8String;
        TEST_CONTEXT(where.c_str());
        const std::string place = "line " + std::to_string(i + 1);
        CHECK_STR_EQ(line, wanted, place.c_str());
        if (g_failures > 20) break;
    }
}

}  // namespace story

// Never on screen. A sheet is only said to be there.
@interface StoryWindow : NSWindow
@property (nonatomic) BOOL storyVisible;
@property (nonatomic, strong) NSWindow *storySheet;
@end
@implementation StoryWindow
- (NSWindowOcclusionState)occlusionState { return self.storyVisible ? NSWindowOcclusionStateVisible : 0; }
- (NSWindow *)attachedSheet { return self.storySheet; }
- (CGFloat)backingScaleFactor { return 2; }
@end

// What a view reads of an event.
@interface StoryEvent : NSEvent
@property (nonatomic) NSEventType storyType;
@property (nonatomic) NSPoint storyLocation;
@property (nonatomic) NSEventModifierFlags storyModifiers;
@property (nonatomic, copy) NSString *storyCharacters;
@property (nonatomic, copy) NSString *storyTyped;                  // with the modifiers, if that is something else
@property (nonatomic, strong) NSTrackingArea *storyArea;
@property (nonatomic) CGFloat storyX, storyY;                      // of a scroll or a swipe
@property (nonatomic) BOOL storyPrecise;
@property (nonatomic) NSEventPhase storyPhase, storyMomentum;
@property (nonatomic) NSTimeInterval storyTime;
@end
@implementation StoryEvent
- (NSEventType)type { return self.storyType; }
- (NSPoint)locationInWindow { return self.storyLocation; }
- (NSEventModifierFlags)modifierFlags { return self.storyModifiers; }
- (NSString *)characters { return self.storyTyped ?: self.storyCharacters; }
- (NSString *)charactersIgnoringModifiers { return self.storyCharacters; }
- (BOOL)isARepeat { return NO; }
- (NSTrackingArea *)trackingArea { return self.storyArea; }
- (CGFloat)scrollingDeltaX { return self.storyX; }
- (CGFloat)scrollingDeltaY { return self.storyY; }
- (CGFloat)deltaX { return self.storyX; }
- (CGFloat)deltaY { return self.storyY; }
- (BOOL)hasPreciseScrollingDeltas { return self.storyPrecise; }
- (NSEventPhase)phase { return self.storyPhase; }
- (NSEventPhase)momentumPhase { return self.storyMomentum; }
- (NSTimeInterval)timestamp { return self.storyTime; }
- (NSInteger)clickCount { return 1; }
@end

// Behind the view: takes what the view passes on.
@interface StoryParent : NSView
@end
@implementation StoryParent
- (void)scrollWheel:(NSEvent *)event { story::note("passed on: a scroll"); }
- (void)swipeWithEvent:(NSEvent *)event { story::note("passed on: a swipe"); }
- (void)keyDown:(NSEvent *)event { story::note("passed on: a key"); }
@end

static inline StoryWindow *StoryMakeWindow(NSSize size) {
    StoryWindow *window = [[StoryWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered
                                                             defer:YES];
    window.releasedWhenClosed = NO;
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    window.contentView = [[StoryParent alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    return window;
}
