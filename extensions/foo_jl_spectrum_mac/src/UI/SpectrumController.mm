//
//  SpectrumController.mm
//  foo_jl_spectrum_mac
//

#import "SpectrumController.h"
#include "../../../../shared/PixelSnap.h"
#include "Bridge.h"
#include "../Integration/SpectrumServices.h"
#include "spectrum/HostPresentation.h"
#include "spectrum/PanelMenu.h"
#include "spectrum/SpectrumSession.h"
#include "spectrum/fb2k/SpectrumHost.h"
#include "spectrum/fb2k/SpectrumSource.h"
#include <Carbon/Carbon.h>  // kVK_Escape
#import <QuartzCore/QuartzCore.h>

@interface SpectrumController () {
    std::unique_ptr<jl::spectrum::SpectrumSession> _session;
    jl::SettingsChanged::Token _settingsChanged;
    jl::spectrum::QuitHook _quitHook;
    id _displayLink;            // CADisplayLink (macOS 14+); otherwise _timer drives ticks
    NSTimer *_timer;
    NSVisualEffectView *_glassEffectView;
    // From the host's parameters at init; never saved, never changed by a
    // settings reload. Classic unless JL Shell hosts the panel.
    jl::spectrum::SlotPresentation _presentation;
}
@property (nonatomic, readwrite) SpectrumView *spectrumView;
- (void)shutdownForQuit;
- (void)displayLinkFired:(CADisplayLink *)link API_AVAILABLE(macos(14.0));
@end

// CADisplayLink retains its target; this weak trampoline keeps the link from
// holding the controller alive.
API_AVAILABLE(macos(14.0))
@interface SpectrumDisplayLinkTarget : NSObject
@property (nonatomic, weak) SpectrumController *controller;
- (void)displayLinkFired:(CADisplayLink *)link;
@end

@implementation SpectrumDisplayLinkTarget
- (void)displayLinkFired:(CADisplayLink *)link {
    [self.controller displayLinkFired:link];
}
@end

#pragma mark - Full-screen window

// Hosts its own SpectrumController in a native full-screen Space, so the panel
// stays in the foobar2000 layout. Closes itself once full screen is exited.
@interface SpectrumFullScreenWindow : NSWindow <NSWindowDelegate>
@property (nonatomic, strong) SpectrumController *spectrumController;
- (void)exitFullScreen;
@end

namespace {
    // At most one full-screen spectrum; main thread only.
    SpectrumFullScreenWindow *g_fullScreenWindow = nil;
}

@implementation SpectrumFullScreenWindow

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

@implementation SpectrumController

- (instancetype)initWithParameters:(NSDictionary *)parameters {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _session = std::make_unique<jl::spectrum::SpectrumSession>(std::make_unique<jl::spectrum::SpectrumSource>(), spectrumServices().clock);
        _presentation = jl::spectrum::presentationFor(jl::hostSlot(jl::hostParameters(parameters)));
    }
    return self;
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 120)];
    container.wantsLayer = YES;
    // In a JL Shell slot the shell's panel rounds and clips.
    container.layer.cornerRadius = _presentation.containerRadius;
    container.layer.masksToBounds = _presentation.containerRadius > 0;

    SpectrumView *view = [[SpectrumView alloc] initWithFrame:container.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.hostTransparent = _presentation.transparent;
    view.ignoresColourMode = !_presentation.honourColourPin;
    view.delegate = self;
    self.spectrumView = view;

    [container addSubview:view];
    self.view = container;

    [self updateColorMode];
    [self updateGlassBackground];
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.spectrumView);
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
    _settingsChanged = spectrumServices().settingsChanged.add([weakSelf](const jl::SettingsChange &) {
        [weakSelf applySettings];
    });

    _quitHook = jl::spectrum::QuitHook([weakSelf] { [weakSelf shutdownForQuit]; });

    // Start now as well: appearance callbacks are not guaranteed for a view
    // hosted inside the foobar2000 layout. Ticks guard on window visibility.
    [self startTimer];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self startTimer];
}

// Hidden (a page or tab switch, a folded pane) or the window ordered out:
// stop drawing and clear what is shown, but keep the stream.
- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    _session->clear();
    [self.spectrumView clearBars];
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
    // The view caches orientation and margins that the "Auto" bar count
    // depends on, so it reloads first.
    [self.spectrumView reloadSettings];
    _session->apply(*spectrumServices().settings, (int)[self.spectrumView autoBarCount]);

    [self updateColorMode];
    [self updateGlassBackground];
}

// Light or Dark pins the panel's appearance, so the system colours drawn in
// it and the glass follow the chosen colour pair; System leaves foobar2000's
- (void)updateColorMode {
    using namespace jl::spectrum;
    NSAppearanceName name = nil;
    // In a JL Shell slot the panel follows the shell's appearance.
    if (const auto dark = pinnedDark(getColorMode(*spectrumServices().settings), _presentation.honourColourPin))
        name = *dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)updateGlassBackground {
    using namespace jl::spectrum;
    // In a JL Shell slot the shell draws the background: no blur of our own.
    BOOL glass = !_presentation.transparent && spectrumServices().settings->getBool(kKeyGlassBackground, kDefaultGlassBackground);
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
        _glassEffectView = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
        _glassEffectView.material = NSVisualEffectMaterialSidebar;
        _glassEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _glassEffectView.state = NSVisualEffectStateActive;
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:self.spectrumView];
    } else {
        [_glassEffectView removeFromSuperview];
        _glassEffectView = nil;
    }
}

#pragma mark - Timer

- (void)startTimer {
    [self stopTimer];
    if (jl::spectrum::quitting()) return;
    _session->start(CACurrentMediaTime());

    // A display link fires in step with the screen's refresh, so each displayed
    // frame carries exactly one update. A free-running timer drifts against the
    // refresh and shows repeated and skipped frames.
    if (@available(macOS 14.0, *)) {
        // The link belongs to the view's screen; with no window yet,
        // spectrumViewDidMoveToWindow: starts it later.
        if (!self.spectrumView.window) return;
        SpectrumDisplayLinkTarget *target = [[SpectrumDisplayLinkTarget alloc] init];
        target.controller = self;
        CADisplayLink *link = [self.spectrumView displayLinkWithTarget:target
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
    _session->stop();
}

- (void)displayLinkFired:(CADisplayLink *)link {
    if (_session->isDue(link.timestamp)) [self tickAt:link.timestamp];
}

- (void)tickAt:(CFTimeInterval)now {
    @autoreleasepool {
        if (jl::spectrum::quitting()) { [self stopTimer]; return; }
        JLPixelSnapContent(self.view, self.spectrumView);

        // Skip fully covered windows, e.g. the panel while full screen is up.
        NSWindow *window = self.view.window;
        const bool visible = window && !self.view.isHiddenOrHasHiddenAncestor && (window.occlusionState & NSWindowOcclusionStateVisible);
        const auto frame = _session->frame(now, visible, jl::spectrum::isPlaying);
        if (frame.lateBy) jl::spectrum::noteLateStart(*frame.lateBy);
        if (frame.live) [self.spectrumView setSampleRate:_session->sampleRate()];
        if (!frame.changed) {
            // LED segments may still glow after the levels have settled.
            if (visible && [self.spectrumView isGlowing]) [self.spectrumView setNeedsDisplay:YES];
            return;
        }
        const auto &side = _session->side();
        [self.spectrumView setBarsData:_session->bars().data()
                                shadow:_session->shadow().data()
                                 peaks:_session->peaks().data()
                                  side:side.empty() ? nullptr : side.data()
                                 count:(NSInteger)_session->bars().size()];
    }
}

#pragma mark - SpectrumViewDelegate

- (void)spectrumView:(SpectrumView *)view autoBarCountChanged:(NSInteger)count {
    _session->setFittingBars((int)count);
}

- (void)spectrumViewRequestsContextMenu:(SpectrumView *)view atPoint:(NSPoint)point {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(jl::spectrum::panelMenu(g_fullScreenWindow != nil), [weakSelf](int command) { [weakSelf runCommand:command]; });
    menu.title = @"Spectrum Analyzer";
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)runCommand:(int)command {
    switch (command) {
        case jl::spectrum::CommandFullScreen:  [self toggleFullScreen]; break;
        case jl::spectrum::CommandPreferences: jl::spectrum::showPreferencesPage(); break;
        case jl::spectrum::CommandResetPeaks:  _session->resetPeaks(); break;
    }
}

- (void)spectrumViewDidMoveToWindow:(SpectrumView *)view {
    // At quit on_quit has released the streams; creating one now would throw
    // exception_service_not_found when the core tears down.
    if (jl::spectrum::quitting()) { [self stopTimer]; return; }
    if (view.window) {
        _session->open();
        if (!view.isHiddenOrHasHiddenAncestor) [self startTimer];
    } else {
        [self stopTimer];
        _session->close();
        [view clearBars];
    }
}

// viewDidAppear starts the timer too; this covers a panel that was hidden
// when it entered the window, should the host not send appearance callbacks.
- (void)spectrumViewDidUnhide:(SpectrumView *)view {
    if (jl::spectrum::quitting() || _displayLink || _timer) return;
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [self startTimer];
}

- (void)spectrumViewRequestsFullScreenToggle:(SpectrumView *)view {
    [self toggleFullScreen];
}

- (void)spectrumViewRequestsPeakReset:(SpectrumView *)view {
    _session->resetPeaks();
}

// From the panel this opens the full-screen window; from inside it (or while
// one is already open) it exits.
- (void)toggleFullScreen {
    if (g_fullScreenWindow) { [g_fullScreenWindow exitFullScreen]; return; }
    if (jl::spectrum::quitting()) return;

    NSScreen *screen = self.view.window.screen ?: NSScreen.mainScreen;
    const NSRect frame = screen.visibleFrame;

    SpectrumFullScreenWindow *w = [[SpectrumFullScreenWindow alloc]
        initWithContentRect:frame
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered
                      defer:NO];
    w.releasedWhenClosed = NO;
    w.title = @"Spectrum Analyzer";
    w.titleVisibility = NSWindowTitleHidden;
    w.titlebarAppearsTransparent = YES;
    w.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
    w.delegate = w;

    // The controller's view opts out of autoresizing masks, so pin it inside
    // a plain content view rather than making it the window's content view.
    SpectrumController *controller = [[SpectrumController alloc] init];
    NSView *spectrum = controller.view;
    spectrum.layer.cornerRadius = 0;
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
    [content addSubview:spectrum];
    [NSLayoutConstraint activateConstraints:@[
        [spectrum.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [spectrum.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [spectrum.topAnchor constraintEqualToAnchor:content.topAnchor],
        [spectrum.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    ]];
    w.contentView = content;
    w.spectrumController = controller;

    g_fullScreenWindow = w;
    [w makeKeyAndOrderFront:nil];
    [w toggleFullScreen:nil];
}

@end
