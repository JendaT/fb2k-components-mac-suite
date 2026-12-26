//
//  ShellTestHost.mm
//  foo_jl_shell
//

#import "ShellTestHost.h"

#import "../src/UI/JLShellHost.h"
#include "../src/Integration/ComponentInfo.h"

#include "Bridge.h"
#include "Services.h"
#include "shell/fb2k/SdkAudio.h"
#include "shell/fb2k/SdkPlaylists.h"

#import <objc/runtime.h>

#include <algorithm>
#include <vector>

using namespace jl;
using namespace jl::shell;

/// An element of another component.
@interface ShellTestElementView : NSView
@property (nonatomic, copy) NSString* text;  // "name@slot"
@end

@interface ShellTestControls : NSViewController
@end
@implementation ShellTestControls
- (void)playbackControlsCustomize:(id)sender { ++shelltest::host().customized; }
@end

static NSHashTable<ShellTestElementView*>* elementsInWindow() {
    static NSHashTable* const table = [NSHashTable weakObjectsHashTable];
    return table;
}

@implementation ShellTestElementView

- (void)viewWillMoveToWindow:(NSWindow*)window {
    [super viewWillMoveToWindow:window];
    if ((window != nil) == (self.window != nil)) return;
    auto& host = shelltest::host();
    host.note((window ? "+ " : "- ") + str(self.text));
    if ([self.text hasPrefix:@"playback_controls@"]) {
        host.controlsNow += window ? 1 : -1;
        host.controlsMost = std::max(host.controlsMost, host.controlsNow);
    }
    if (window) {
        [elementsInWindow() addObject:self];
    } else {
        [elementsInWindow() removeObject:self];
    }
}

@end

namespace {

bool installed(NSString* name) {
    return shelltest::host().installed.count(str(name)) != 0;
}

class TraceLog final : public Log {
public:
    void line(std::string_view text) override {
        // The start line has the version, which the recorded traces must outlive.
        constexpr std::string_view version = SHELL_VERSION;
        if (text.starts_with(version)) text.remove_prefix(version.size() + 1);
        shelltest::host().note("  " + std::string(text));
    }
};

class NoAudio final : public AudioChoices {
public:
    std::vector<AudioDevice> devices() override { return {}; }
    void setDevice(const Uuid&, const Uuid&) override {}
    DspPresets presets() override { return {}; }
    bool selectPreset(std::size_t) override { return false; }
    std::shared_ptr<void> watchDevices(std::function<void()>) override { return nullptr; }
    ObserverList<>::Token watchPresets(std::function<void()>) override { return {}; }
};

class NoPlaylists final : public ActivePlaylistSource {
public:
    std::shared_ptr<void> watch(Changed) override { return std::make_shared<int>(0); }
    std::optional<GuidBytes> guidAt(std::size_t) override { return std::nullopt; }
    std::optional<GuidBytes> active() override { return std::nullopt; }
};

void answer(Class cls, SEL selector, id block) {
    Method method = class_getInstanceMethod(cls, selector);
    method_setImplementation(method, imp_implementationWithBlock(block));
}

/// The system's state, as the test sets it.
void replaceSystemAnswers() {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        answer(object_getClass(NSEvent.class), @selector(pressedMouseButtons), ^NSUInteger(id) { return shelltest::host().mouseDown ? 1 : 0; });
        answer(NSApplication.class, @selector(isActive), ^BOOL(id) { return YES; });
        Class workspace = object_getClass(NSWorkspace.sharedWorkspace);
        answer(workspace, @selector(accessibilityDisplayShouldReduceMotion), ^BOOL(id) { return shelltest::host().reduceMotion; });
        answer(workspace, @selector(accessibilityDisplayShouldReduceTransparency), ^BOOL(id) { return NO; });
        answer(workspace, @selector(accessibilityDisplayShouldIncreaseContrast), ^BOOL(id) { return NO; });
    });
}

std::string points(double v) {
    return str([NSString stringWithFormat:@"%.6g", v]);
}

}  // namespace

JL_COMPONENT_BEGIN(shell)

ShellConfig& config() {
    static ShellConfig config(makeMemorySettings());
    return config;
}

QuitState& quitState() {
    static QuitState state;
    return state;
}

ShellLog& shellLog() {
    static ShellLog log(std::make_shared<TraceLog>());
    return log;
}

const ShellPlatform& platform() {
    static const ShellPlatform platform{.executor = makeExecutor(), .mouseButtonDown = [] { return shelltest::host().mouseDown; }};
    return platform;
}

std::optional<bool> playing() { return shelltest::host().playing; }

ObserverList<>& playbackChanged() {
    static ObserverList<> list;
    return list;
}

bool showPreferences() { return false; }

AudioChoices& audioChoices() {
    static NoAudio audio;
    return audio;
}

ActivePlaylistWatch& activePlaylistWatch() {
    static NoPlaylists source;
    static ActivePlaylistWatch& watch =
        *new ActivePlaylistWatch(source, config(), quitState(), shellLog(), *platform().executor, platform().mouseButtonDown);
    return watch;
}

JL_COMPONENT_END

NSViewController* JLShellInstantiateElement(NSString* name, NSDictionary<NSString*, NSString*>* params, NSString** error) {
    if (!installed(name)) {
        if (error) *error = @"isn't installed";
        return nil;
    }
    ShellTestElementView* view = [[ShellTestElementView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    view.text = [NSString stringWithFormat:@"%@@%@", name, params[@"jl_slot"]];
    const bool customizes = shelltest::host().controlsCustomize && [name isEqualToString:@"playback_controls"];
    NSViewController* controller = [[(customizes ? ShellTestControls.class : NSViewController.class) alloc] initWithNibName:nil bundle:nil];
    controller.view = view;
    return controller;
}

void JLShellLog(NSString* message) { shellLog().line(str(message)); }
void JLShellEnableFileLog(void) {}
void JLShellLogElementCensus(void) {}
BOOL JLShellElementResolves(NSString* name) { return installed(name); }
NSString* JLShellElementIdentity(NSString* name) { return installed(name) ? name : nil; }
NSString* JLShellElementDisplayName(NSString* name) { return nil; }

namespace shelltest {

Host& host() {
    static Host instance;
    return instance;
}

void reset() {
    [NSApplication sharedApplication];
    replaceSystemAnswers();
    SettingsStore& store = config().store();
    for (const std::string& key : store.keys(std::string(ShellConfig::kPrefix))) store.erase(key);
    host() = {};
    host().installed = {"plorg", "playlist-picker", "simplaylist", "albumart_ext", "biography", "jl_fileinfo", "playback_controls",
                        "waveform-seekbar", "spectrum", "vectorscope", "spectrogram", "queue_manager", "albumlist", "jl_search", "playlist"};
}

void settle(NSWindow* window, double seconds) {
    // A timer like the shell's own, so that on a busy machine none that was
    // due before it is still waiting.
    bool passed = seconds <= 0;
    TimerToken timer;
    if (!passed) timer = platform().executor->after(Millis(static_cast<int>(seconds * 1000)), [&passed] { passed = true; }, WhileTracking::Wait);
    // A turn may queue work for the next; the last ones find nothing more.
    for (int turns = 0; turns < 6 || !passed; ++turns) {
        @autoreleasepool {
            [window layoutIfNeeded];
            __block BOOL reached = NO;
            dispatch_async(dispatch_get_main_queue(), ^{ reached = YES; });
            while (!reached) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
    }
}

NSSplitViewController* outerSplit(NSViewController* shell) {
    for (NSViewController* child in shell.childViewControllers) {
        if ([child isKindOfClass:NSSplitViewController.class]) return (NSSplitViewController*)child;
    }
    return nil;
}

std::string layoutText(NSWindow* window, NSViewController* shell) {
    const NSSize size = window.contentView.frame.size;
    std::string text = "= " + points(size.width) + "x" + points(size.height) + " columns";
    for (NSSplitViewItem* item in outerSplit(shell).splitViewItems) {
        text += " " + (item.collapsed ? std::string("off") : points(NSWidth(item.viewController.view.frame))) + "/" + points(item.minimumThickness);
    }
    std::vector<std::string> lines;
    for (ShellTestElementView* view in elementsInWindow()) {
        std::string line = "\n    " + str(view.text);
        if (view.hiddenOrHasHiddenAncestor) {
            line += " hidden";
        } else {
            const NSRect r = [view convertRect:view.bounds toView:window.contentView];
            line += " " + points(NSMinX(r)) + "," + points(NSMinY(r)) + " " + points(NSWidth(r)) + "x" + points(NSHeight(r));
        }
        lines.push_back(line);
    }
    std::sort(lines.begin(), lines.end());
    for (const std::string& line : lines) text += line;
    return text;
}

}  // namespace shelltest
