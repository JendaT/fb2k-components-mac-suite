//
//  SpectrumController.mm
//  foo_jl_spectrum_mac
//

#import "SpectrumController.h"
#include "../../../../shared/PixelSnap.h"
#include "../Core/ShellHostParams.h"
#include "../Core/SpectrumAnalyzer.h"
#include "../Core/SpectrumConfig.h"
#include "../Core/SpectrumMath.h"
#include <memory>
#include <vector>
#include <mutex>
#include <atomic>
#include <algorithm>
#include <Carbon/Carbon.h>  // kVK_Escape
#import <QuartzCore/QuartzCore.h>

@interface SpectrumController () {
    std::unique_ptr<SpectrumAnalyzer> _analyzer;
    SpectrumAnalyzer::Settings _settings;  // last applied, for view-sized bar count updates
    bool _autoBars;             // bar count follows the view size ("Auto" bars, or Curve mode)
    bool _isoBars;              // bars on the ISO 1/3-octave bands
    double _cfgMinHz, _cfgMaxHz; // Lowest / Highest frequency as set (ISO bars: the bands centred within)
    double _isoNyquist;         // ISO bars: the Nyquist frequency the bands were picked for
    id _displayLink;            // CADisplayLink (macOS 14+); otherwise _timer drives ticks
    NSTimer *_timer;
    CFTimeInterval _lastTick;   // time of the previous tick, 0 before the first
    NSVisualEffectView *_glassEffectView;
    // From the host's parameters at init; never saved, never changed by a
    // settings reload. Classic unless JL Shell hosts the panel.
    spectrum_host::SlotPresentation _presentation;
    // The "first live frame" console line: when the panel was last shown and
    // whether playback was running then.
    CFTimeInterval _timerStartedAt;  // startTimer's time, until the first tick
    CFTimeInterval _shownAt;         // 0 once a live frame came, or not shown
    BOOL _shownPlaying;
    BOOL _visibleTicking;            // the previous tick drew (shown, uncovered)
    bool _wasActive;                 // the analyzer was settling at the previous tick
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

// Registry of live controllers so we can release visualisation streams before
// the core tears down the vis backend at quit. Holding an open stream during
// component shutdown triggers exception_service_not_found.
namespace {
    std::mutex g_controllersMutex;
    std::vector<__weak SpectrumController*> g_controllers;
    std::atomic<bool> g_shutdown{false};

    void registerController(SpectrumController* c) {
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        g_controllers.push_back(c);
    }
    void unregisterController(SpectrumController* c) {
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        g_controllers.erase(std::remove_if(g_controllers.begin(), g_controllers.end(),
            [c](__weak SpectrumController* w){ return w == nil || w == c; }),
            g_controllers.end());
    }
}

// Whether a track is playing and not paused, for the "first live frame" line.
static bool isPlaybackRunning() {
    try {
        auto pc = playback_control::get();
        return pc.is_valid() && pc->is_playing() && !pc->is_paused();
    } catch (...) {
        return false;
    }
}

// Release streams and stop timers before the service system shuts down.
class spectrum_initquit : public initquit {
public:
    void on_quit() override {
        g_shutdown.store(true);
        std::lock_guard<std::mutex> lock(g_controllersMutex);
        for (__weak SpectrumController* w : g_controllers) {
            SpectrumController* c = w;
            if (c) [c shutdownForQuit];
        }
    }
};
FB2K_SERVICE_FACTORY(spectrum_initquit);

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
        _analyzer = std::make_unique<SpectrumAnalyzer>();
        _presentation = spectrum_host::presentationFor(spectrum_host::fromParameters(parameters));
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

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:spectrum_config::kSettingsChangedNotification
                                               object:nil];

    registerController(self);

    // Start now as well: appearance callbacks are not guaranteed for a view
    // hosted inside the foobar2000 layout. Ticks guard on window visibility.
    [self startTimer];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self startTimer];
}

// Hidden (a page or tab switch, a folded pane) or the window ordered out:
// stop drawing and clear what is shown, but keep the stream. A new stream has
// no audio for the first seconds of playback (SpectrumAnalyzer.h), which was
// the delay before the bars moved each time the panel was shown again.
// Peaks held until clicked stay: they are what the user is collecting.
- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    _analyzer->reset(/*keepHeldPeaks*/ true);
    _wasActive = false;
    [self pushToView];
}

- (void)shutdownForQuit {
    [self stopTimer];
    if (_analyzer) _analyzer->suspend();
}

- (void)dealloc {
    [self stopTimer];
    unregisterController(self);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Settings

- (void)applySettings {
    using namespace spectrum_config;
    // The view caches orientation and margins that the "Auto" bar count
    // depends on, so it reloads first.
    [self.spectrumView reloadSettings];

    SpectrumAnalyzer::Settings s;
    // Curve mode always draws at the view's full resolution (Curve detail
    // smooths it instead); the Bars setting only applies to Bars mode.
    const bool curve = getConfigInt(kKeyDrawMode, kDefaultDrawMode) == DrawModeCurve;
    s.barCount  = (int)getConfigInt(kKeyBarCount, kDefaultBarCount);
    _autoBars   = s.barCount == kBarCountAuto || curve;
    s.octaveFraction = curve ? getCurveOctaveFraction() : 0;
    if (_autoBars) s.barCount = (int)[self.spectrumView autoBarCount];
    s.fftSize   = (int)getConfigInt(kKeyFftSize, kDefaultFftSize);
    s.window    = getWindowType();
    s.minHz     = (double)getConfigInt(kKeyMinHz, kDefaultMinHz);
    s.maxHz     = (double)getConfigInt(kKeyMaxHz, kDefaultMaxHz);
    s.smoothing = (int)getConfigInt(kKeySmoothing, kDefaultSmoothing);
    s.smoothingMode = getSmoothingMode();
    s.rmsMs     = getRmsMs();
    s.stereoMode = getStereoMode();
    s.slopeDbPerOct = getConfigInt(kKeySlopeTenths, kDefaultSlopeTenths) / 10.0f;
    s.freqScale = (int)getConfigInt(kKeyFreqScale, kDefaultFreqScale);
    _cfgMinHz   = s.minHz;
    _cfgMaxHz   = s.maxHz;
    _isoBars    = !curve && s.barCount == kBarCountIso;
    if (_isoBars) [self applyIsoBandsTo:s];
    s.peakHold  = getConfigBool(kKeyPeakHold, kDefaultPeakHold);
    s.peakHoldForever = getConfigBool(kKeyPeakHoldForever, kDefaultPeakHoldForever);
    s.topDb     = (float)getTopDb();
    s.rangeDb   = (float)getRangeDb();

    // Map friendly 0-100 sliders / ms to concrete per-frame rates (60fps timer).
    double shadowSpeed = getConfigInt(kKeyShadowFallSpeed, kDefaultShadowFallSpeed) / 100.0;
    int    peakHoldMs  = (int)std::clamp<int64_t>(getConfigInt(kKeyPeakHoldMs, kDefaultPeakHoldMs), 0, kMaxPeakHoldMs);
    s.shadowFall     = (float)(0.001 + shadowSpeed * 0.0275);   // ~0.001 (slow) .. 0.0285 (fast)
    if (s.smoothingMode == SmoothingRms && s.rmsMs > 0) {
        // An RMS curve falls at most 10*log10(e)/tau dB/s (power decaying with
        // nothing coming in), slow enough that most fixed shadow rates would
        // fall faster and stay hidden under it. Scale the slider to 15-90% of
        // that rate so the shadow always trails the curve.
        const double curveFallDbPerSec = 10.0 * std::log10(std::exp(1.0)) / (s.rmsMs / 1000.0);
        const double curveFall = curveFallDbPerSec / 60.0 / s.rangeDb;
        s.shadowFall = (float)(curveFall * (0.15 + 0.75 * shadowSpeed));
    }
    // Peak smoothing: the release in height per frame, like the peak fall.
    const double releaseDbPerSec = getReleaseDbPerSec();
    s.releaseFall    = (float)(releaseDbPerSec / 60.0 / s.rangeDb);
    if (s.smoothingMode == SmoothingPeak) {
        // The bars fall at the release rate, about as fast as the fixed
        // shadow rates, which would stay hidden under them. Scale the slider
        // to 15-90% of that rate, as for RMS, so the shadow trails the bars.
        s.shadowFall = (float)(s.releaseFall * (0.15 + 0.75 * shadowSpeed));
    }
    s.peakFall       = (float)(getPeakFallDbPerSec() / 60.0 / s.rangeDb);
    s.peakHoldSec    = (float)(peakHoldMs / 1000.0);

    _settings = s;
    _analyzer->configure(s);

    [self updateColorMode];
    [self updateGlassBackground];
}

// 1/3-octave bars: the ISO bands centred within Lowest / Highest frequency
// that fit below the current Nyquist frequency, at their exact edges on a
// log axis. configure() would raise a count below four, and Settings limits
// edges to Nyquist, so both are settled here. The view picks the same bands
// for its labels and readout.
- (void)applyIsoBandsTo:(SpectrumAnalyzer::Settings &)s {
    _isoNyquist = _analyzer->sampleRate() * 0.5;
    const spectrum_math::IsoBandRange r = spectrum_math::isoBandRange(_cfgMinHz, _cfgMaxHz, _isoNyquist);
    s.barCount   = r.count;
    s.minHz      = r.loHz;
    s.maxHz      = r.hiHz;
    s.freqScale  = spectrum_config::FreqScaleLog;
    s.exactEdges = true;
}

- (void)handleSettingsChanged:(NSNotification *)note {
    [self applySettings];
}

// Light or Dark pins the panel's appearance, so the system colours drawn in
// it and the glass follow the chosen colour pair; System leaves foobar2000's
- (void)updateColorMode {
    using namespace spectrum_config;
    NSAppearanceName name = nil;
    // In a JL Shell slot the panel follows the shell's appearance.
    switch (_presentation.honourColourPin ? getColorMode() : (int)ColorModeSystem) {
        case ColorModeLight: name = NSAppearanceNameAqua; break;
        case ColorModeDark:  name = NSAppearanceNameDarkAqua; break;
        default: break;
    }
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)updateGlassBackground {
    using namespace spectrum_config;
    // In a JL Shell slot the shell draws the background: no blur of our own.
    BOOL glass = !_presentation.transparent && getConfigBool(kKeyGlassBackground, kDefaultGlassBackground);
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

// Shortest time between ticks. On fast displays this takes every second (or
// third) refresh, an even cadence of 60-90 fps instead of drawing at up to 240 Hz.
static const CFTimeInterval kMinTickInterval = 0.0105;

- (void)startTimer {
    [self stopTimer];
    if (g_shutdown.load()) return;
    _lastTick = 0;
    _timerStartedAt = CACurrentMediaTime();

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
    _visibleTicking = NO;
    _timerStartedAt = 0;
    _shownAt = 0;
}

- (void)displayLinkFired:(CADisplayLink *)link {
    const CFTimeInterval now = link.timestamp;
    if (_lastTick > 0 && now - _lastTick < kMinTickInterval) return;
    [self tickAt:now];
}

- (void)tickAt:(CFTimeInterval)now {
    @autoreleasepool {
        if (g_shutdown.load()) { [self stopTimer]; return; }
        const double dt = _lastTick > 0 ? now - _lastTick : 1.0 / 60.0;
        _lastTick = now;
        JLPixelSnapContent(self.view, self.spectrumView);

        NSWindow *window = self.view.window;
        // Skip fully covered windows, e.g. the panel while full screen is up.
        if (!window || self.view.isHiddenOrHasHiddenAncestor ||
            !(window.occlusionState & NSWindowOcclusionStateVisible)) {
            _visibleTicking = NO;
            _timerStartedAt = 0;
            _shownAt = 0;
            return;
        }
        if (!_visibleTicking) {
            _visibleTicking = YES;
            _shownAt = _timerStartedAt > 0 ? _timerStartedAt : now;
            _timerStartedAt = 0;
            _shownPlaying = isPlaybackRunning();
        }

        bool live = _analyzer->tick(dt);
        if (live && _shownAt > 0) {
            // The panel keeps its stream through a hide, so it starts at once
            // and should not log this. The full-screen window's controller
            // creates its own stream when its view enters that window, and a
            // new stream waits about one output buffer for audio, so a
            // full-screen open during playback is expected to log it.
            const double ms = (now - _shownAt) * 1000.0;
            if (_shownPlaying && ms > 250.0) {
                FB2K_console_formatter() << "[Spectrum] first live frame " << (int)ms << " ms after shown";
            }
            _shownAt = 0;
        }
        self.spectrumView.playing = live;
        if (live) [self.spectrumView setSampleRate:_analyzer->sampleRate()];
        // ISO bars: a new sample rate can add or drop the 20k band.
        if (_isoBars && _analyzer->sampleRate() * 0.5 != _isoNyquist) {
            [self applyIsoBandsTo:_settings];
            _analyzer->configure(_settings);
        }

        // Redraw while there is live audio or bars/peaks are still settling,
        // and once more for the frame they settled in. After that, LED bars
        // may still glow: redraw the same levels until the glow has faded.
        const bool active = _analyzer->isActive();
        if (live || active || _wasActive) [self pushToView];
        else if ([self.spectrumView isGlowing]) [self.spectrumView setNeedsDisplay:YES];
        _wasActive = active;
    }
}

// Hand the analyzer's current levels to the view, which redraws.
- (void)pushToView {
    const auto &bars = _analyzer->bars();
    const auto &shadow = _analyzer->shadow();
    const auto &peaks = _analyzer->peaks();
    const auto &side = _analyzer->side();
    [self.spectrumView setBarsData:bars.data()
                            shadow:shadow.data()
                             peaks:peaks.data()
                              side:(side.size() == bars.size() ? side.data() : nullptr)
                             count:(NSInteger)bars.size()];
}

// Start the peaks again from the current levels. Pushed at once: while
// stopped the ticks send nothing.
- (void)resetPeaks {
    _analyzer->resetPeaks();
    [self pushToView];
}

#pragma mark - SpectrumViewDelegate

- (void)spectrumView:(SpectrumView *)view autoBarCountChanged:(NSInteger)count {
    if (!_autoBars || count == _settings.barCount) return;
    _settings.barCount = (int)count;
    _analyzer->configure(_settings);
}

- (void)spectrumViewRequestsContextMenu:(SpectrumView *)view atPoint:(NSPoint)point {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Spectrum Analyzer"];
    NSMenuItem *fullScreen = [[NSMenuItem alloc] initWithTitle:g_fullScreenWindow ? @"Exit Full Screen" : @"Full Screen"
                                                        action:@selector(menuToggleFullScreen:)
                                                 keyEquivalent:@""];
    fullScreen.target = self;
    [menu addItem:fullScreen];
    NSMenuItem *resetPeaks = [[NSMenuItem alloc] initWithTitle:@"Reset Peaks"
                                                        action:@selector(menuResetPeaks:)
                                                 keyEquivalent:@""];
    resetPeaks.target = self;
    [menu addItem:resetPeaks];
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *prefs = [[NSMenuItem alloc] initWithTitle:@"Preferences..."
                                                   action:@selector(menuShowPreferences:)
                                            keyEquivalent:@""];
    prefs.target = self;
    [menu addItem:prefs];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)spectrumViewDidMoveToWindow:(SpectrumView *)view {
    // At quit on_quit has released the streams; creating one now would throw
    // exception_service_not_found when the core tears down.
    if (g_shutdown.load()) { [self stopTimer]; return; }
    if (view.window) {
        // Hidden or not: by the time a hidden page or folded pane is shown,
        // the stream has its audio.
        _analyzer->ensureStream();
        if (!view.isHiddenOrHasHiddenAncestor) [self startTimer];
    } else {
        [self stopTimer];
        _analyzer->suspend();
        [view clearBars];
    }
}

// viewDidAppear starts the timer too; this covers a panel that was hidden
// when it entered the window, should the host not send appearance callbacks.
- (void)spectrumViewDidUnhide:(SpectrumView *)view {
    if (g_shutdown.load() || _displayLink || _timer) return;
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [self startTimer];
}

- (void)spectrumViewRequestsFullScreenToggle:(SpectrumView *)view {
    [self toggleFullScreen];
}

- (void)spectrumViewRequestsPeakReset:(SpectrumView *)view {
    [self resetPeaks];
}

- (void)menuResetPeaks:(NSMenuItem *)sender {
    [self resetPeaks];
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

- (void)menuShowPreferences:(NSMenuItem *)sender {
    @try {
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) {
            uiControl->show_preferences(spectrum_config::guid_preferences_page);
        }
    } @catch (...) {
        console::error("[Spectrum] Failed to open preferences");
    }
}

@end
