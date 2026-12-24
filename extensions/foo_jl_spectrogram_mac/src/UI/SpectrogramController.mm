//
//  SpectrogramController.mm
//  foo_jl_spectrogram_mac
//

#import "SpectrogramController.h"
#include "../../../../shared/PixelSnap.h"
#include "../Core/ShellHostParams.h"
#include "../Core/SpectrogramConfig.h"
#include "../Core/SpectrogramCore.h"
#include "../Core/SpectrogramVdsp.h"
#include "../Integration/SpectrogramSource.h"
#include <memory>
#include <vector>
#include <mutex>
#include <atomic>
#include <algorithm>
#include <Carbon/Carbon.h>  // kVK_Escape
#import <QuartzCore/QuartzCore.h>

namespace {
    // Shortest time between ticks. On fast displays this takes every second (or
    // third) refresh, an even cadence of 60-90 fps instead of drawing at up to 240 Hz.
    const CFTimeInterval kMinTickInterval = 0.0105;
}

@interface SpectrogramController () {
    std::unique_ptr<SpectrogramEngine> _engine;
    std::unique_ptr<SpectrogramSource> _source;
    std::vector<float> _samples;
    std::vector<float> _levels;
    id _displayLink;         // CADisplayLink (macOS 14+); otherwise _timer drives ticks
    NSTimer *_timer;
    CFTimeInterval _lastTick; // time of the previous tick, 0 before the first

    int    _channel;
    int    _scrollSpeed;     // points per second
    bool   _frozen;
    SpectrogramClock _clock;
    // From the host's parameters at init; never saved, never changed by a
    // settings reload. Classic unless JL Shell hosts the panel.
    spectrogram_host::SlotPresentation _presentation;
}
@property (nonatomic, readwrite) SpectrogramView *spectrogramView;
- (void)shutdownForQuit;
- (void)displayLinkFired:(CADisplayLink *)link API_AVAILABLE(macos(14.0));
@end

// CADisplayLink retains its target; this weak trampoline keeps the link from
// holding the controller alive.
API_AVAILABLE(macos(14.0))
@interface SpectrogramDisplayLinkTarget : NSObject
@property (nonatomic, weak) SpectrogramController *controller;
- (void)displayLinkFired:(CADisplayLink *)link;
@end

@implementation SpectrogramDisplayLinkTarget
- (void)displayLinkFired:(CADisplayLink *)link {
    [self.controller displayLinkFired:link];
}
@end

// Registry of live controllers so we can release visualisation streams before
// the core tears down the vis backend at quit. Holding an open stream during
// component shutdown triggers exception_service_not_found.
namespace {
    std::mutex g_controllersMutex;
    std::vector<__weak SpectrogramController*> g_controllers;
    std::atomic<bool> g_shutdown{false};

    void registerController(SpectrogramController* c) {
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        g_controllers.push_back(c);
    }
    void unregisterController(SpectrogramController* c) {
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        g_controllers.erase(std::remove_if(g_controllers.begin(), g_controllers.end(),
            [c](__weak SpectrogramController* w){ return w == nil || w == c; }),
            g_controllers.end());
    }
}

// Release streams and stop timers before the service system shuts down.
class spectrogram_initquit : public initquit {
public:
    void on_quit() override {
        g_shutdown.store(true);
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        for (__weak SpectrogramController* w : g_controllers) {
            SpectrogramController* c = w;
            if (c) [c shutdownForQuit];
        }
    }
};
FB2K_SERVICE_FACTORY(spectrogram_initquit);

#pragma mark - Full-screen window

// Hosts its own SpectrogramController in a native full-screen Space, so the
// panel stays in the foobar2000 layout. Closes itself once full screen is exited.
@interface SpectrogramFullScreenWindow : NSWindow <NSWindowDelegate>
@property (nonatomic, strong) SpectrogramController *spectrogramController;
- (void)exitFullScreen;
@end

namespace {
    // At most one full-screen spectrogram; main thread only.
    SpectrogramFullScreenWindow *g_fullScreenWindow = nil;
}

@implementation SpectrogramFullScreenWindow

- (void)exitFullScreen {
    if (self.styleMask & NSWindowStyleMaskFullScreen) [self toggleFullScreen:nil];
    else [self close];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape) { [self exitFullScreen]; return; }
    [super keyDown:event];
}

- (void)windowDidExitFullScreen:(NSNotification *)note {
    [self close];
}

- (void)windowDidFailToEnterFullScreen:(NSWindow *)window {
    [self close];
}

- (void)windowWillClose:(NSNotification *)note {
    if (g_fullScreenWindow == self) g_fullScreenWindow = nil;
}

@end

@implementation SpectrogramController

- (instancetype)initWithParameters:(NSDictionary *)parameters {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _engine = std::make_unique<SpectrogramEngine>(spectrogramVdspLevels);
        _source = std::make_unique<SpectrogramSource>();
        _presentation = spectrogram_host::presentationFor(spectrogram_host::fromParameters(parameters));
    }
    return self;
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    container.wantsLayer = YES;
    // In a JL Shell slot the shell's panel rounds and clips.
    container.layer.cornerRadius = _presentation.containerRadius;
    container.layer.masksToBounds = _presentation.containerRadius > 0;

    SpectrogramView *view = [[SpectrogramView alloc] initWithFrame:container.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    // Before the first draw; viewDidLoad's applySettings reloads the view's
    // settings, which replaces the appearance its init pinned from Use.
    view.hostTransparent = _presentation.transparent;
    view.ignoresColourMode = !_presentation.honourColourPin;
    view.delegate = self;
    self.spectrogramView = view;

    [container addSubview:view];
    self.view = container;
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.spectrogramView);
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    // The shell sizes its slots itself.
    if (_presentation.requiredMinSize) {
        [NSLayoutConstraint activateConstraints:@[
            [self.view.widthAnchor constraintGreaterThanOrEqualToConstant:80],
            [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:40]
        ]];
    }

    [self applySettings];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:spectrogram_config::kSettingsChangedNotification
                                               object:nil];

    registerController(self);

    // Start now as well: appearance callbacks are not guaranteed for a view
    // hosted inside the foobar2000 layout. tick guards on window visibility.
    [self startTimer];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self startTimer];
}

// Hidden (a page or tab switch, a folded pane) or the window ordered out:
// stop drawing but keep the stream and the picture. A new stream has no audio
// for the first seconds of playback (SpectrogramSource.h), which was the delay
// before the picture moved each time the panel was shown again. The clock
// starts over, so the columns drawn after the next show join the kept picture
// with a visible seam.
- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    _clock.reset();
}

- (void)shutdownForQuit {
    [self stopTimer];
    [self suspendSource];
}

// Releases the stream: the view left its window, or quit.
- (void)suspendSource {
    if (_source) _source->suspend();
    _clock.reset();
}

- (void)dealloc {
    [self stopTimer];
    unregisterController(self);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Settings

- (void)applySettings {
    using namespace spectrogram_config;
    [self.spectrogramView reloadSettings];

    SpectrogramEngine::Settings s;
    s.fftSize  = (int)getConfigInt(kKeyFftSize, kDefaultFftSize);
    s.mode     = (int)getConfigInt(kKeyAnalysisMode, kDefaultAnalysisMode);
    s.window   = (int)getConfigInt(kKeyWindow, kDefaultWindow);
    s.scale    = (int)getConfigInt(kKeyFreqScale, kDefaultFreqScale);
    s.minHz    = (double)getConfigInt(kKeyMinHz, kDefaultMinHz);
    s.maxHz    = (double)getConfigInt(kKeyMaxHz, kDefaultMaxHz);
    s.topDb    = (float)getConfigInt(kKeyTopDb, kDefaultTopDb);
    s.rangeDb  = (float)getConfigInt(kKeyRangeDb, kDefaultRangeDb);
    s.slopeDb  = (float)getConfigInt(kKeySlopeTenths, kDefaultSlopeTenths) / 10.0f;
    _engine->configure(s);

    _channel = (int)getConfigInt(kKeyChannel, kDefaultChannel);
    _scrollSpeed = (int)std::max<int64_t>(10, std::min<int64_t>(getConfigInt(kKeyScrollSpeed, kDefaultScrollSpeed), 480));
}

- (void)handleSettingsChanged:(NSNotification *)note {
    [self applySettings];
}

#pragma mark - Timer

- (void)startTimer {
    [self stopTimer];
    if (g_shutdown.load()) return;
    _lastTick = 0;

    // A display link fires in step with the screen's refresh, so each displayed
    // frame moves the picture by the same amount. A free-running timer drifts
    // against the refresh and shows repeated and skipped frames.
    if (@available(macOS 14.0, *)) {
        // The link belongs to the view's screen; with no window yet,
        // spectrogramViewDidMoveToWindow: starts it later.
        if (!self.spectrogramView.window) return;
        SpectrogramDisplayLinkTarget *target = [[SpectrogramDisplayLinkTarget alloc] init];
        target.controller = self;
        CADisplayLink *link = [self.spectrogramView displayLinkWithTarget:target
                                                                 selector:@selector(displayLinkFired:)];
        link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 60);
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        _displayLink = link;
        return;
    }

    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0
                                             repeats:YES
                                               block:^(NSTimer *t) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { [t invalidate]; return; }
        [self tickAt:CACurrentMediaTime()];
    }];
    [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stopTimer {
    [_displayLink invalidate];
    _displayLink = nil;
    [_timer invalidate];
    _timer = nil;
}

- (void)displayLinkFired:(CADisplayLink *)link {
    const CFTimeInterval now = link.timestamp;
    if (_lastTick > 0 && now - _lastTick < kMinTickInterval) return;
    [self tickAt:now];
}

// Whether the core is playing and not paused. The stream time alone cannot
// tell a pause from a gap in its updates.
static bool playbackRunning() {
    try {
        auto pc = playback_control::get();
        return pc->is_playing() && !pc->is_paused();
    } catch (...) {
        return false;
    }
}

// Columns sit on a fixed time grid (one per device pixel of travel). Each tick
// renders the grid points SpectrogramClock says the display has passed.
- (void)tickAt:(CFTimeInterval)host {
    @autoreleasepool {
        if (g_shutdown.load()) { [self stopTimer]; return; }
        _lastTick = host;

        NSWindow *window = self.view.window;
        if (!window || self.view.isHiddenOrHasHiddenAncestor) return;
        JLPixelSnapContent(self.view, self.spectrogramView);
        // Skip fully covered windows, e.g. the panel while full screen is up.
        if (!(window.occlusionState & NSWindowOcclusionStateVisible)) {
            _clock.reset();
            return;
        }

        SpectrogramView *view = self.spectrogramView;
        const NSInteger rows = [view plotRows];
        if (_frozen || rows <= 0 || !playbackRunning()) {
            _clock.reset();
            return;
        }

        double streamTime = 0;
        const bool haveStreamTime = _source->now(streamTime);
        const double hop = 1.0 / (_scrollSpeed * [view columnsPerPoint]);
        const int due = _clock.due(host, haveStreamTime, streamTime, hop);

        _engine->setRows((int)rows);
        _levels.resize((size_t)rows);

        int produced = 0;
        bool retried = false;
        while (produced < due) {
            const double time = _clock.next(hop);
            _engine->setSampleRate(_source->sampleRate());
            if (!_source->read(time, _engine->windowLength(), _channel, _samples)) {
                // A new sample rate changes the window length: read again.
                // Otherwise the audio is not there yet; pick up next tick.
                if (!retried && _source->sampleRate() != _engine->sampleRate()) {
                    retried = true;
                    continue;
                }
                break;
            }
            _engine->renderColumn(_samples.data(), _levels.data());
            [view appendColumn:_levels.data() rows:rows];
            _clock.advance(hop);
            produced++;
        }
        // Every frame, so the sub-column phase keeps the picture moving evenly.
        [view flushWithPhase:_clock.phase(hop)];
    }
}

#pragma mark - SpectrogramViewDelegate

- (void)spectrogramViewDidMoveToWindow:(SpectrogramView *)view {
    // At quit on_quit has released the streams; creating one now would throw
    // exception_service_not_found when the core tears down.
    if (g_shutdown.load()) { [self stopTimer]; return; }
    if (view.window) {
        // Hidden or not: by the time a hidden page or folded pane is shown,
        // the stream has its audio. A display link is tied to its window's
        // screen: make a new one, once the view is visible.
        _source->ensureStream();
        if (!view.isHiddenOrHasHiddenAncestor) [self startTimer];
    } else {
        [self stopTimer];
        [self suspendSource];
    }
}

// viewDidAppear starts the timer too; this covers a panel that was hidden
// when it entered the window, should the host not send appearance callbacks.
- (void)spectrogramViewDidUnhide:(SpectrogramView *)view {
    if (g_shutdown.load() || _displayLink || _timer) return;
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [self startTimer];
}

- (void)spectrogramViewRequestsContextMenu:(SpectrogramView *)view atPoint:(NSPoint)point {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Spectrogram"];

    NSMenuItem *fullScreen = [[NSMenuItem alloc] initWithTitle:g_fullScreenWindow ? @"Exit Full Screen" : @"Full Screen"
                                                        action:@selector(menuToggleFullScreen:)
                                                 keyEquivalent:@""];
    fullScreen.target = self;
    [menu addItem:fullScreen];
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *freeze = [[NSMenuItem alloc] initWithTitle:@"Freeze"
                                                    action:@selector(menuToggleFreeze:)
                                             keyEquivalent:@""];
    freeze.target = self;
    freeze.state = _frozen ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:freeze];

    NSMenuItem *clear = [[NSMenuItem alloc] initWithTitle:@"Clear"
                                                   action:@selector(menuClear:)
                                            keyEquivalent:@""];
    clear.target = self;
    [menu addItem:clear];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *prefs = [[NSMenuItem alloc] initWithTitle:@"Preferences..."
                                                   action:@selector(menuShowPreferences:)
                                            keyEquivalent:@""];
    prefs.target = self;
    [menu addItem:prefs];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)spectrogramViewRequestsFullScreenToggle:(SpectrogramView *)view {
    [self toggleFullScreen];
}

- (void)menuToggleFullScreen:(NSMenuItem *)sender {
    [self toggleFullScreen];
}

// From the panel this opens the full-screen window; from inside it (or while
// one is already open) it exits.
- (void)toggleFullScreen {
    if (g_fullScreenWindow) { [g_fullScreenWindow exitFullScreen]; return; }
    if (g_shutdown.load()) return;

    NSScreen *screen = self.view.window.screen ?: NSScreen.mainScreen;
    const NSRect frame = screen.visibleFrame;

    SpectrogramFullScreenWindow *w = [[SpectrogramFullScreenWindow alloc]
        initWithContentRect:frame
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered
                      defer:NO];
    w.releasedWhenClosed = NO;
    w.title = @"Spectrogram";
    w.titleVisibility = NSWindowTitleHidden;
    w.titlebarAppearsTransparent = YES;
    w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    w.delegate = w;

    // The controller's view opts out of autoresizing masks, so pin it inside
    // a plain content view rather than making it the window's content view.
    SpectrogramController *controller = [[SpectrogramController alloc] init];
    NSView *spectrogram = controller.view;
    spectrogram.layer.cornerRadius = 0;
    controller.spectrogramView.fullScreen = YES;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [content addSubview:spectrogram];
    [NSLayoutConstraint activateConstraints:@[
        [spectrogram.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [spectrogram.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [spectrogram.topAnchor constraintEqualToAnchor:content.topAnchor],
        [spectrogram.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    w.contentView = content;
    w.spectrogramController = controller;

    g_fullScreenWindow = w;
    [w makeKeyAndOrderFront:nil];
    [w toggleFullScreen:nil];
}

- (void)menuToggleFreeze:(NSMenuItem *)sender {
    _frozen = !_frozen;
}

- (void)menuClear:(NSMenuItem *)sender {
    [self.spectrogramView clear];
}

- (void)menuShowPreferences:(NSMenuItem *)sender {
    @try {
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) {
            uiControl->show_preferences(spectrogram_config::guid_preferences_page);
        }
    } @catch (...) {
        console::error("[Spectrogram] Failed to open preferences");
    }
}

@end
