//
//  ControllerSequenceTests.mm
//  foo_jl_shell
//
//  The whole shell with its real views in a window that never shows, taken
//  through sequences of settings, divider drags and resizes. The recorded
//  ones (fixtures/) hold every log line, which element entered or left the
//  window and when, and every frame that changed. The random ones hold what
//  must be true after any step: the shell never resizes its window, as long
//  as the columns fit into it, and there is one Playback Controls, never
//  two. The last tests hold what happens where they don't fit.
//
//  With SHELL_TRACES set to a folder, the traces are written there.
//

#import "ShellTestHost.h"

#import "../src/UI/JLShellController.h"
#import "../src/UI/JLShellMenu.h"
#import "../src/UI/JLShellTheme.h"

#include "Bridge.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "shell/ShellGeometry.h"

#include <cstdint>
#include <cstdio>
#include <map>
#include <sstream>

using namespace jl;
using namespace jl::shell;
using shelltest::host;

namespace {

void set(const char* key, const std::string& value) { config().saveString(key, value); }
void set(const char* key, int value) { config().saveInt(key, value); }

struct Shell {
    NSWindow* window;
    JLShellController* controller;
    NSSize size;
    std::string shown;  // the last layout

    explicit Shell(double width = 1200, double height = 760, NSDictionary* parameters = @{}) : size(NSMakeSize(width, height)) {
        window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                               backing:NSBackingStoreBuffered
                                                 defer:YES];
        window.releasedWhenClosed = NO;
        controller = [[JLShellController alloc] initWithParameters:parameters];
        NSView* view = controller.view;
        view.frame = window.contentView.bounds;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        host().note("> start");
        [window.contentView addSubview:view];
        shelltest::settle(window);
        takeSize();
        finish();
    }
    ~Shell() {
        @autoreleasepool {
            [controller.view removeFromSuperview];
            controller = nil;
            shelltest::settle(window);
            window = nil;
        }
        shelltest::settle(nil);
    }
    Shell(const Shell&) = delete;

    /// The window as it is now: it can't be smaller than what is in it.
    void takeSize() { size = window.contentView.frame.size; }

    /// Notes what changed in the layout and checks what always holds.
    void finish(double seconds = 0) {
        shelltest::settle(window, seconds);
        const std::string now = shelltest::layoutText(window, controller);
        std::istringstream lines(now);
        for (std::string line; std::getline(lines, line);) {
            if (("\n" + shown + "\n").find("\n" + line + "\n") == std::string::npos) host().note(line);
        }
        shown = now;
        const NSSize got = window.contentView.frame.size;
        CHECK_EQ(got.width, size.width);
        CHECK_EQ(got.height, size.height);
        CHECK_EQ(host().controlsNow, 1);
        CHECK_EQ(host().controlsMost, 1);
    }
    void change(const std::string& name, const std::function<void()>& write, double seconds = 0) {
        host().note("> " + name);
        write();
        config().postChanged();
        finish(seconds);
    }
    void resize(double width, double height) {
        host().note("> window " + num::fixed(width, 0) + "x" + num::fixed(height, 0));
        [window setContentSize:NSMakeSize(width, height)];
        shelltest::settle(window);
        takeSize();
        finish();
    }
    /// Drags the divider beside a side until the side is `width` wide.
    void drag(bool inspector, double width) {
        host().note(std::string("> drag the ") + (inspector ? "inspector" : "sidebar") + " to " + num::fixed(width, 0));
        NSSplitView* split = shelltest::outerSplit(controller).splitView;
        const NSInteger last = (NSInteger)split.arrangedSubviews.count - 1;
        host().mouseDown = true;
        if (inspector) {
            [split setPosition:NSWidth(split.bounds) - width - split.dividerThickness ofDividerAtIndex:last - 1];
        } else {
            [split setPosition:width ofDividerAtIndex:0];
        }
        shelltest::settle(window);
        host().mouseDown = false;
        finish(0.4);
        host().note("  stored " + std::to_string(config().loadInt(keys::kSidebarWidth, 0)) + " " +
                    std::to_string(config().loadInt(keys::kInspectorWidth, 0)));
    }
    /// The item of the shell's menu whose title starts so.
    void choose(NSString* title, double seconds = 0) {
        host().note("> menu " + str(title));
        NSMenu* menu = [(id<JLShellMenuProvider>)controller shellMenu];
        for (NSInteger i = 0; i < menu.numberOfItems; ++i) {
            if ([[menu itemAtIndex:i].title hasPrefix:title]) {
                [menu performActionForItemAtIndex:i];
                break;
            }
        }
        finish(seconds);
    }
    void play(bool playing) {
        host().note(playing ? "> play" : "> stop");
        host().playing = playing;
        playbackChanged().notify();
        finish();
    }
};

void writeTrace(const std::string& name) {
    const char* folder = std::getenv("SHELL_TRACES");
    if (!folder) return;
    const std::string& trace = host().trace;
    [data(std::make_shared<const Bytes>(trace.begin(), trace.end())) writeToFile:[@(folder) stringByAppendingFormat:@"/%s.txt", name.c_str()]
                                                                      atomically:YES];
}

void compare(const char* name) {
    writeTrace(name);
    const std::string expected = str([NSString stringWithContentsOfFile:[@JL_FIXTURES stringByAppendingFormat:@"/%s.txt", name]
                                                               encoding:NSUTF8StringEncoding error:nil]);
    std::istringstream left(host().trace), right(expected);
    std::string a, b, step;
    while (true) {
        const bool more = static_cast<bool>(std::getline(left, a)), wanted = static_cast<bool>(std::getline(right, b));
        if (!more && !wanted) break;
        if (more != wanted) a = more ? a : "(end)", b = wanted ? b : "(end)";
        if (b.starts_with(">")) step = b;
        CHECK_EQ(step + " | " + a, step + " | " + b);
        if (a != b) break;  // the rest follows from it
    }
}

const char* const kPlaces[] = {"bar", "sidebar", "middle", "inspector"};

void waveTop(const std::string& place) {
    set(keys::kLayoutPreset, "wave_top");
    set(keys::kTitlebar, "standard");
    set(keys::kControlsPlace, place);
}

}  // namespace

TEST(everyMoveOfTheControls) {
    shelltest::reset();
    waveTop("bar");
    {
        Shell shell;
        // Each of the twelve moves once.
        for (const char* place : {"sidebar", "bar", "middle", "bar", "inspector", "sidebar", "middle", "sidebar", "inspector", "middle",
                                  "inspector", "bar"}) {
            shell.change(std::string("controls ") + place, [&] { set(keys::kControlsPlace, place); });
        }
    }
    compare("moves");
}

TEST(theSidesUnderEveryPlace) {
    for (const char* place : kPlaces) {
        shelltest::reset();
        waveTop(place);
        set(keys::kPaneOpen, 1);
        set(keys::kSidebarDrawerOpen, 1);
        {
            Shell shell;
            shell.change("no sidebar", [] { set(keys::kShowSidebar, 0); });
            shell.change("no inspector", [] { set(keys::kShowInspector, 0); });
            shell.change("sidebar", [] { set(keys::kShowSidebar, 1); });
            shell.change("inspector", [] { set(keys::kShowInspector, 1); });
            shell.change("another sidebar element", [] { set(keys::kSidebarElement, "playlist-picker"); });
            shell.change("both drawers", [] { set(keys::kSidebarDrawer, "albumlist"); set(keys::kInspectorDrawer, "none"); });
            shell.change("bar at the bottom", [] { set(keys::kLayoutPreset, "bar_bottom"); });
            shell.change("waveform on top", [] { set(keys::kLayoutPreset, "wave_top"); });
            shell.play(false);
            shell.choose(@"Hide Vis");
            shell.play(true);
            shell.choose(@"Spectrogram over");
            shell.change("the pages' element, no pane", [] { set(keys::kPlaylistElement, "jl_search"); set(keys::kVisElements, "none"); });
        }
        compare((std::string("sides_") + place).c_str());
    }
}

TEST(widthsUnderEveryPlace) {
    for (const char* place : kPlaces) {
        shelltest::reset();
        waveTop(place);
        set(keys::kSidebarWidth, 260);
        {
            Shell shell(1000, 700);
            shell.drag(false, 300);
            shell.drag(true, 360);
            shell.resize(860, 700);
            shell.resize(1300, 700);
            shell.change("controls bar", [] { set(keys::kControlsPlace, "bar"); });
            shell.change("controls back", [&] { set(keys::kControlsPlace, place); });
            shell.change("no sidebar", [] { set(keys::kShowSidebar, 0); });
            shell.drag(true, 240);
            shell.change("sidebar", [] { set(keys::kShowSidebar, 1); });
        }
        compare((std::string("widths_") + place).c_str());
    }
}

/// The width a side comes with: the remembered one when it first shows after
/// the start, its present one when it is replaced, here less than remembered.
TEST(widthsOfNewSides) {
    shelltest::reset();
    waveTop("bar");
    set(keys::kSidebarWidth, 211);
    set(keys::kShowSidebar, 0);
    {
        Shell shell;
        shell.change("sidebar", [] { set(keys::kShowSidebar, 1); });
        shell.drag(false, 290);
        shell.change("another sidebar element", [] { set(keys::kSidebarElement, "playlist-picker"); });
    }
    set(keys::kSidebarWidth, 320);
    set(keys::kInspectorWidth, 380);
    {
        Shell shell(900, 700);
        shell.change("the first sidebar element", [] { set(keys::kSidebarElement, "plorg"); });
        shell.change("an inspector element gone", [] { host().installed.erase("jl_fileinfo"); });
        shell.resize(1200, 700);
        shell.change("no sidebar", [] { set(keys::kShowSidebar, 0); });
        shell.change("another hidden element", [] { set(keys::kSidebarElement, "playlist-picker"); });
        shell.change("sidebar", [] { set(keys::kShowSidebar, 1); });
        shell.change("no sidebar", [] { set(keys::kShowSidebar, 0); });
        shell.change("sidebar with the first element", [] { set(keys::kSidebarElement, "plorg"); set(keys::kShowSidebar, 1); });
    }
    compare("new_sides");
}

TEST(theControlsAreCustomizedFromTheMenu) {
    for (const bool can : {false, true}) {
        shelltest::reset();
        host().controlsCustomize = can;
        waveTop("bar");
        Shell shell;
        const auto entry = [&] { return [[(id<JLShellMenuProvider>)shell.controller shellMenu] indexOfItemWithTitle:@"Customize Playback Controls\u2026"] >= 0; };
        int times = 0;
        for (const char* place : {"bar", "sidebar", "middle", "bar"}) {
            shell.change(place, [&] { set(keys::kControlsPlace, place); });
            CHECK_EQ(entry(), can);
            shell.choose(@"Customize");
            CHECK_EQ(host().customized, can ? ++times : 0);
        }
        // Beside the waveform.
        shell.change("bar at the bottom", [] { set(keys::kLayoutPreset, "bar_bottom"); });
        CHECK_EQ(entry(), can);
    }
}

TEST(theControlsWidthMovesTheSlotsOnly) {
    shelltest::reset();
    set(keys::kLayoutPreset, "bar_bottom");
    set(keys::kTitlebar, "standard");
    set(keys::kControlsWidth, 400);
    Shell shell;  // 1200 wide: 1160 for both
    const auto has = [&](const char* line) { return shell.shown.find(line) != std::string::npos; };
    CHECK(has("playback_controls@bar 20,16 400x60") && has("waveform-seekbar@bar 432,16 748x60"));
    host().trace.clear();
    shell.change("wider", [] { set(keys::kControlsWidth, 640); });
    CHECK(has("playback_controls@bar 20,16 640x60") && has("waveform-seekbar@bar 672,16 508x60"));
    CHECK_EQ(host().trace, "> wider\n    playback_controls@bar 20,16 640x60\n    waveform-seekbar@bar 672,16 508x60\n");
    shell.change("waveform on top", [] { set(keys::kLayoutPreset, "wave_top"); });
    CHECK(has("playback_controls@bar 20,16 1160x60"));
    shell.change("bar at the bottom", [] { set(keys::kLayoutPreset, "bar_bottom"); });
    CHECK(has("playback_controls@bar 20,16 640x60"));
    shell.change("standard", [] { set(keys::kControlsWidth, 320); });
    CHECK(has("playback_controls@bar 20,16 320x60") && has("waveform-seekbar@bar 352,16 828x60"));
}

TEST(startedInANarrowWindow) {
    shelltest::reset();
    waveTop("inspector");
    set(keys::kPaneOpen, 1);
    {
        Shell shell(700, 420);
        shell.resize(780, 420);
        shell.change("controls sidebar", [] { set(keys::kControlsPlace, "sidebar"); });
        shell.resize(1100, 420);
        shell.change("controls middle", [] { set(keys::kControlsPlace, "middle"); });
        shell.change("bar at the bottom", [] { set(keys::kLayoutPreset, "bar_bottom"); });
        shell.resize(1100, 700);
    }
    compare("narrow");
}

TEST(tabsMode) {
    shelltest::reset();
    {
        Shell shell(1000, 700, @{@"mode" : @"tabs", @"controls" : @"playback_controls", @"sidebar" : @"plorg", @"inspector" : @"biography,jl_fileinfo",
                                 @"meter" : @"0"});
        shell.change("ignored", [] { set(keys::kShowSidebar, 0); });
        shell.change("the pages' element", [] { set(keys::kPlaylistElement, "playlist"); });
        shell.drag(false, 260);
    }
    // Recorded with Liquid Glass; the bar has another surface without it.
    if (JLShellHasLiquidGlass()) {
        compare("tabs");
    } else {
        std::printf("tabsMode: not compared, this system has no Liquid Glass\n");
    }
}

/// A generator of its own, so that a seed means the same everywhere.
struct Dice {
    std::uint32_t state;
    int below(int n) {
        state = state * 1664525u + 1013904223u;
        return static_cast<int>((state >> 16) % static_cast<std::uint32_t>(n));
    }
};

/// Tall: every column has room for both parts of a fold, whatever happens.
/// Short: down to the least height a column can have, so folds open at
/// lowered minimums; the titlebar stays, see aTitlebarInAShortWindow.
static void randomSteps(std::uint32_t seed, bool tall, int count, double seconds) {
    Dice dice{seed};
    const auto pick = [&](std::initializer_list<const char*> values) { return std::string(values.begin()[dice.below(static_cast<int>(values.size()))]); };
    waveTop(kPlaces[seed % 4]);
    for (const char* key : {keys::kPaneOpen, keys::kSidebarDrawerOpen, keys::kInspectorDrawerOpen}) set(key, dice.below(2));
    const auto height = [&] { return tall ? 620 + 40 * dice.below(6) : 440 + 30 * dice.below(6); };
    const int width = 1060 + 80 * dice.below(5);  // both sides at their widest fit
    Shell shell(width, height());
    for (int i = 0; i < count; ++i) {
        const auto one = [&] {
            switch (dice.below(11)) {
                case 0: case 1: case 2: set(keys::kControlsPlace, pick({"bar", "sidebar", "middle", "inspector"})); break;
                case 3: set(keys::kShowSidebar, dice.below(2)); break;
                case 4: set(keys::kShowInspector, dice.below(2)); break;
                case 5: set(keys::kLayoutPreset, pick({"wave_top", "wave_top", "bar_bottom"})); break;
                case 6: set(keys::kSidebarElement, pick({"plorg", "playlist-picker"})); break;
                case 7: set(keys::kSidebarDrawer, pick({"none", "albumlist", "queue_manager,albumlist"})); break;
                case 8: set(keys::kInspectorDrawer, pick({"none", "albumlist"})); break;
                case 9: if (tall) set(keys::kTitlebar, pick({"standard", "full_bleed", "compact"})); break;
                case 10: set(keys::kVisElements, pick({"none", "spectrum", "spectrum,vectorscope"})); break;
            }
        };
        switch (dice.below(9)) {
            case 0: shell.play(dice.below(2)); break;
            case 1: shell.choose(dice.below(2) ? @"Show" : @"Hide", seconds); break;
            case 2: {
                const int columns = 1060 + 50 * dice.below(9);
                shell.resize(columns, height());
                break;
            }
            case 3: {
                const bool inspector = dice.below(2);
                NSArray<NSSplitViewItem*>* items = shelltest::outerSplit(shell.controller).splitViewItems;
                if (!(inspector ? items.lastObject : items.firstObject).collapsed) shell.drag(inspector, 200 + 20 * dice.below(10));
                break;
            }
            default: shell.change("change", [&] { for (int n = 1 + dice.below(3); n > 0; --n) one(); }, seconds);
        }
    }
}

TEST(randomSequencesKeepTheWindowAndOneControls) {
    const char* seeds = std::getenv("SHELL_SEEDS");
    for (std::uint32_t seed = 1, last = seeds ? static_cast<std::uint32_t>(std::atoi(seeds)) : 8; seed <= last; ++seed) {
        shelltest::reset();
        randomSteps(seed, seed % 8 < 4, 25, 0);
        writeTrace("random_" + std::to_string(seed));
    }
}

TEST(animatedSequencesDoToo) {
    for (std::uint32_t seed = 101; seed <= 102; ++seed) {
        shelltest::reset();
        host().reduceMotion = false;
        randomSteps(seed, seed == 101, 12, 0.35);
        writeTrace("animated_" + std::to_string(seed));
    }
}

// Three ways in which the shell does resize its window today.

TEST(aWideSideInANarrowWindow) {
    shelltest::reset();
    waveTop("bar");
    set(keys::kSidebarWidth, 320);
    Shell shell(1000, 600);
    shell.change("no sidebar", [] { set(keys::kShowSidebar, 0); });
    shell.resize(840, 600);
    // It comes back at 320, and the content and the inspector would have to
    // give up more than they can: they give up next to nothing.
    set(keys::kShowSidebar, 1);
    config().postChanged();
    shelltest::settle(shell.window);
    CHECK_EQ(shell.window.contentView.frame.size.width, 1152.0);
    shell.takeSize();
    shell.finish();
}

TEST(aTitlebarInAShortWindow) {
    shelltest::reset();
    waveTop("bar");
    set(keys::kSidebarDrawerOpen, 1);
    Shell shell(1000, 510);
    // The new titlebar takes its height before the open drawer is fitted.
    host().note("> compact");
    set(keys::kTitlebar, "compact");
    config().postChanged();
    shelltest::settle(shell.window);
    const double grown = shell.window.contentView.frame.size.height;
    CHECK(grown > 510 && grown < 540);
    shell.takeSize();
    shell.finish();
}

TEST(theWaveformComesBackInAShortWindow) {
    shelltest::reset();
    waveTop("bar");
    host().playing = false;
    Shell shell(1000, 400);
    // The band wants 90 more, and the pages keep 160.
    host().playing = true;
    playbackChanged().notify();
    shelltest::settle(shell.window);
    CHECK_EQ(shell.window.contentView.frame.size.height, 404.0);
    shell.takeSize();
    shell.finish();
}
