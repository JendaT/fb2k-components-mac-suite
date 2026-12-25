//
//  StackedFramesTests.mm
//  foo_jl_playback_controls_ext
//
//  Where the stacked view puts its items, at every width from 238 to 1000 and
//  at a few heights and sizes that aren't whole, on screens of one and two
//  pixels to the point. Line by line against Tests/fixtures/stacked-frames.txt,
//  recorded on macOS 27.3.1 while Auto Layout placed them.
//  JL_RECORD=1 writes the file anew.
//
// TEST_DEPS: src/UI/PlaybackControlsStackedView.mm src/UI/PlaybackPlayButton.mm src/UI/TrackInfoView.mm src/UI/VolumeSliderView.mm ../../shared/mac/MacBridge.mm
// TEST_LIBS: -framework Cocoa -framework QuartzCore -DJL_OBJC_PREFIX=playback_controls_tests

#import <Cocoa/Cocoa.h>
#import "../src/UI/PlaybackControlsStackedView.h"
#include "TestHarness.h"

#include <cstdlib>
#include <fstream>
#include <vector>

static CGFloat g_scale = 1;

@interface ScaledWindow : NSWindow
@end
@implementation ScaledWindow
- (CGFloat)backingScaleFactor { return g_scale; }
@end

static std::vector<std::string> g_lines;

static std::string number(double value) {
    char text[32];
    snprintf(text, sizeof text, "%g", value);
    return text;
}

// A distance that grows with the width reads the same at each: "W" or "W-80".
static std::string byWidth(double value, double width) {
    const double less = width - value;
    return less == 0 ? "W" : "W-" + number(less);
}

static NSWindow *g_window = nil;

static jl::playback_controls::VolumeMemory g_memory{jl::makeMemorySettings()};

static PlaybackControlsStackedView *viewShowing(NSString *time) {
    PlaybackControlsStackedView *view = [[PlaybackControlsStackedView alloc] initWithMemory:g_memory];
    [g_window.contentView addSubview:view];
    [view updateTrackInfoWithTopRow:@"Artist - Title" bottomRow:time];
    return view;
}

static std::string framesAt(NSSize size, PlaybackControlsStackedView *view, BOOL relative) {
    view.frame = NSMakeRect(0, 0, size.width, size.height);
    [g_window.contentView layoutSubtreeIfNeeded];

    std::string line;
    for (NSString *key in @[ @"trackInfoView", @"previousButton", @"stopButton", @"playPauseButton", @"nextButton",
                             @"timeLabel", @"volumeSlider" ]) {
        NSView *item = [view valueForKey:key];
        const NSRect r = [item alignmentRectForFrame:item.frame];
        const BOOL last = [key isEqual:@"volumeSlider"], title = [key isEqual:@"trackInfoView"];
        const BOOL rest = [key isEqual:@"timeLabel"] && r.size.width > 0;
        line += (line.empty() ? "" : " | ") + (relative && last ? byWidth(r.origin.x, size.width) : number(r.origin.x)) + ","
            + number(r.origin.y) + " "
            + (relative && (title || rest) ? byWidth(r.size.width, size.width) : number(r.size.width)) + "x"
            + number(r.size.height);
    }
    return line;
}

static void recordEveryWidth() {
    // The time takes the width that its text needs, which depends on the system's font. So there is either no text,
    // or more than fits.
    NSString *endless = [@"" stringByPaddingToLength:400 withString:@"0:00 " startingAtIndex:0];
    for (NSString *time in @[ @"", endless ]) {
        for (double height : {52., 60., 120.}) {
            g_lines.push_back((time.length ? "long time, height " : "no time, height ") + number(height));
            PlaybackControlsStackedView *view = viewShowing(time);
            std::string last;
            for (int width = 238; width <= 1000; width++) {
                const std::string frames = framesAt(NSMakeSize(width, height), view, YES);
                if (frames != last) g_lines.push_back("  from " + std::to_string(width) + ": " + frames);
                last = frames;
            }
            [view removeFromSuperview];
        }
    }
}

static void recordOtherSizes() {
    for (NSSize size : {NSMakeSize(320, 51), NSMakeSize(320, 59), NSMakeSize(320, 63), NSMakeSize(320, 40), NSMakeSize(320, 0),
                        NSMakeSize(320.5, 61), NSMakeSize(320.3, 60.7), NSMakeSize(411.75, 60.25), NSMakeSize(237, 60),
                        NSMakeSize(200, 60), NSMakeSize(100, 60), NSMakeSize(0, 0)}) {
        PlaybackControlsStackedView *view = viewShowing(@"");
        g_lines.push_back(number(size.width) + "x" + number(size.height) + ": " + framesAt(size, view, NO));
        [view removeFromSuperview];
    }
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        for (int scale : {1, 2}) {
            g_scale = scale;
            g_window = [[ScaledWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 300)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered
                                                           defer:YES];
            g_window.releasedWhenClosed = NO;
            g_lines.push_back("scale " + std::to_string(scale));
            recordEveryWidth();
            recordOtherSizes();
        }

        std::string path = __FILE__;
        path = path.substr(0, path.rfind('/')) + "/fixtures/stacked-frames.txt";
        if (getenv("JL_RECORD")) {
            std::ofstream out(path);
            for (const std::string &line : g_lines) out << line << '\n';
            printf("recorded %zu lines\n", g_lines.size());
        }
        std::ifstream in(path);
        std::vector<std::string> expected;
        for (std::string line; std::getline(in, line);) expected.push_back(line);
        CHECK_EQ(g_lines.size(), expected.size(), "as many lines as recorded");
        for (size_t i = 0; i < g_lines.size() && i < expected.size(); i++) {
            g_checks++;
            if (g_lines[i] == expected[i]) continue;
            g_failures++;
            printf("FAIL stacked-frames.txt:%zu: got '%s', expected '%s'\n", i + 1, g_lines[i].c_str(), expected[i].c_str());
        }
    }
    TEST_MAIN_END();
}
