//
//  SpectrogramController.mm
//  foo_jl_spectrogram_mac
//

#import "SpectrogramController.h"
#include "../../../../shared/PixelSnap.h"
#include "../Core/SpectrogramCore.h"
#include "../Core/SpectrogramVdsp.h"
#include "../Integration/SpectrogramServices.h"
#include "spectrogram/PanelMenu.h"
#include "spectrogram/SlotPresentation.h"
#include "spectrogram/SpectrogramSession.h"
#include "spectrogram/fb2k/SpectrogramHost.h"
#include "spectrogram/fb2k/SpectrogramSource.h"
#import "Bridge.h"
#include <memory>
#include <Carbon/Carbon.h>  // kVK_Escape
#import <QuartzCore/QuartzCore.h>

@interface SpectrogramController () {
    std::unique_ptr<jl::spectrogram::SpectrogramSession> _session;
    jl::spectrogram::FramePacer _pacer;
    id _displayLink;         // CADisplayLink (macOS 14+); otherwise _timer drives ticks
    NSTimer *_timer;

    // From the host's parameters at init; never saved, never changed by a
    // settings reload. Classic unless JL Shell hosts the panel.
    jl::spectrogram::SlotPresentation _presentation;
    jl::SettingsChanged::Token _settingsChanged;
    jl::spectrogram::QuitHook _quitHook;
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
        _session = std::make_unique<jl::spectrogram::SpectrogramSession>(jl::spectrogram::makeAudioSource(), spectrogramVdspLevels);
        _presentation = jl::spectrogram::presentationFor(jl::hostSlot(jl::hostParameters(parameters)));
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

    __weak typeof(self) weakSelf = self;
    _settingsChanged = spectrogramSettingsChanged().add([weakSelf](const jl::SettingsChange&) { [weakSelf applySettings]; });
    _quitHook = jl::spectrogram::QuitHook([weakSelf] { [weakSelf shutdownForQuit]; });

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
// for the first seconds of playback (AudioSource::open), which was the delay
// before the picture moved each time the panel was shown again. The clock
// starts over, so the columns drawn after the next show join the kept picture
// with a visible seam.
- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    _session->pause();
}

- (void)shutdownForQuit {
    [self stopTimer];
    _session->close();
}

- (void)dealloc {
    [self stopTimer];
}

#pragma mark - Settings

- (void)applySettings {
    [self.spectrogramView reloadSettings];
    _session->apply(spectrogram_config::readAnalysis(spectrogramSettings()));
}

#pragma mark - Timer

- (void)startTimer {
    [self stopTimer];
    if (jl::spectrogram::quitting()) return;
    _pacer.restart();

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
    if (_pacer.due(link.timestamp)) [self tickAt:link.timestamp];
}

- (void)tickAt:(CFTimeInterval)host {
    @autoreleasepool {
        if (jl::spectrogram::quitting()) { [self stopTimer]; return; }
        _pacer.drawn(host);

        NSWindow *window = self.view.window;
        if (!window || self.view.isHiddenOrHasHiddenAncestor) return;
        JLPixelSnapContent(self.view, self.spectrogramView);
        // Skip fully covered windows, e.g. the panel while full screen is up.
        if (!(window.occlusionState & NSWindowOcclusionStateVisible)) {
            _session->pause();
            return;
        }

        SpectrogramView *view = self.spectrogramView;
        const std::optional<double> phase = _session->frame(host, (int)[view plotRows], [view columnsPerPoint],
            [view](const float *levels, int rows) { [view appendColumn:levels rows:rows]; });
        // Every frame, so the sub-column phase keeps the picture moving evenly.
        if (phase) [view flushWithPhase:*phase];
    }
}

#pragma mark - SpectrogramViewDelegate

- (void)spectrogramViewDidMoveToWindow:(SpectrogramView *)view {
    // At quit on_quit has released the streams; creating one now would throw
    // exception_service_not_found when the core tears down.
    if (jl::spectrogram::quitting()) { [self stopTimer]; return; }
    if (view.window) {
        // Hidden or not: by the time a hidden page or folded pane is shown,
        // the stream has its audio. A display link is tied to its window's
        // screen: make a new one, once the view is visible.
        _session->open();
        if (!view.isHiddenOrHasHiddenAncestor) [self startTimer];
    } else {
        [self stopTimer];
        _session->close();
    }
}

// viewDidAppear starts the timer too; this covers a panel that was hidden
// when it entered the window, should the host not send appearance callbacks.
- (void)spectrogramViewDidUnhide:(SpectrogramView *)view {
    if (jl::spectrogram::quitting() || _displayLink || _timer) return;
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [self startTimer];
}

- (void)spectrogramViewRequestsContextMenu:(SpectrogramView *)view atPoint:(NSPoint)point {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(jl::spectrogram::panelMenu(g_fullScreenWindow != nil, _session->frozen()),
                            [weakSelf](int command) { [weakSelf runCommand:command]; });
    menu.title = @"Spectrogram";
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)runCommand:(int)command {
    switch (command) {
        case jl::spectrogram::CommandFullScreen:  [self toggleFullScreen]; break;
        case jl::spectrogram::CommandFreeze:      _session->toggleFrozen(); break;
        case jl::spectrogram::CommandClear:       [self.spectrogramView clear]; break;
        case jl::spectrogram::CommandPreferences: jl::spectrogram::showPreferencesPage(); break;
    }
}

- (void)spectrogramViewRequestsFullScreenToggle:(SpectrogramView *)view {
    [self toggleFullScreen];
}

// From the panel this opens the full-screen window; from inside it (or while
// one is already open) it exits.
- (void)toggleFullScreen {
    if (g_fullScreenWindow) { [g_fullScreenWindow exitFullScreen]; return; }
    if (jl::spectrogram::quitting()) return;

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

@end
