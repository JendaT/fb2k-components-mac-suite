//
//  WaveformSeekbarController.mm
//  foo_wave_seekbar_mac
//
//  View controller for the waveform seekbar UI element
//

#import "WaveformSeekbarController.h"
#include "../fb2k_sdk.h"
#include "../../../../shared/PixelSnap.h"
#include "Bridge.h"
#include "DesignPanelMac.h"
#include "wave_seekbar/fb2k/SeekbarHost.h"

using jl::wave_seekbar::settings::Side;

@interface WaveformSeekbarController ()
@property (nonatomic, readwrite) WaveformSeekbarView *waveformView;
- (CGFloat)screenLength:(Side)side;
- (void)holdLength:(Side)side points:(CGFloat)points;
- (void)freeLength:(Side)side;
- (void)pinAppearance:(NSAppearanceName)name;
- (void)showBlur:(BOOL)on;
- (BOOL)isInSight;
- (void)startPositionTimerSlow:(BOOL)slow;
- (void)stopPositionTimer;
- (void)raisePreferences;
@end

namespace {

// The session's panel: the controller, which owns both
struct ControllerWindow final : jl::wave_seekbar::SessionWindow {
    explicit ControllerWindow(WaveformSeekbarController *owner) : controller(owner) {}

    void redraw() override { [controller.waveformView refreshDisplay]; }
    double length(Side side) override {
        const NSSize size = controller.view.frame.size;
        return side == Side::Width ? size.width : size.height;
    }
    double screenLength(Side side) override { return [controller screenLength:side]; }
    void holdLength(Side side, double points) override { [controller holdLength:side points:points]; }
    void freeLength(Side side) override { [controller freeLength:side]; }
    void pinAppearance(jl::wave_seekbar::settings::ColorMode mode) override {
        using namespace jl::wave_seekbar::settings;
        [controller pinAppearance:mode == ColorModeLight ? NSAppearanceNameAqua : mode == ColorModeDark ? NSAppearanceNameDarkAqua : nil];
    }
    void showBlur(bool on) override { [controller showBlur:on]; }
    bool inSight() override { return [controller isInSight]; }
    void keepOnPixels() override { JLPixelSnapContent(controller.view, controller.waveformView); }
    void startChecks(bool slow) override { [controller startPositionTimerSlow:slow]; }
    void stopChecks() override { [controller stopPositionTimer]; }
    void raisePreferences() override { [controller raisePreferences]; }

    __unsafe_unretained WaveformSeekbarController *controller;
};

}  // namespace

@implementation WaveformSeekbarController {
    // Where the host shows the seekbar, from init (before loadView)
    jl::HostSlot _slot;
    std::unique_ptr<ControllerWindow> _window;
    std::unique_ptr<jl::wave_seekbar::MacDesignPanel> _designs;
    std::unique_ptr<jl::wave_seekbar::SeekbarHost> _host;
    NSTimer *_positionTimer;
    NSLayoutConstraint *_heldWidth, *_heldHeight;   // while the size is locked
    NSVisualEffectView *_glassEffectView;           // Blur background when glass mode is on
    // Whose screen changes resize a locked width or height; covered by others it needs no drawing
    __weak NSWindow *_observedWindow;
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary *)parameters {
    self = [super initWithNibName:nil bundle:nil];
    if (self) _slot = jl::hostSlot(jl::hostParameters(parameters));
    return self;
}

- (void)loadView {
    // Container hosts an optional blur view behind the waveform (glass mode)
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];

    WaveformSeekbarView *view = [[WaveformSeekbarView alloc] initWithFrame:container.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.delegate = self;
    self.waveformView = view;
    _window = std::make_unique<ControllerWindow>(self);
    _designs = std::make_unique<jl::wave_seekbar::MacDesignPanel>(container, view);
    _host = std::make_unique<jl::wave_seekbar::SeekbarHost>(view.scene, *_window, _slot, _designs.get());

    // In a JL Shell slot it clips nothing: the shell's panel has the corners
    const jl::wave_seekbar::SlotPresentation &presentation = _host->session().presentation();
    container.wantsLayer = YES;
    container.layer.cornerRadius = presentation.containerRadius;
    container.layer.masksToBounds = presentation.containerRadius > 0.0;
    if (jl::inShell(_slot)) [view setHostPresentation:presentation];

    [container addSubview:view];
    self.view = container;
    _host->session().applyLook();
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Minimum size for the UI element; a JL Shell slot sizes it instead
    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (_host->session().presentation().requiredMinSize) {
        [NSLayoutConstraint activateConstraints:@[
            [self.view.widthAnchor constraintGreaterThanOrEqualToConstant:jl::wave_seekbar::settings::kMinLockedWidth],
            [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:jl::wave_seekbar::settings::kMinLockedHeight]
        ]];
    }

    // Another display, or its resolution changed
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification object:nil];
    _host->begin();
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.waveformView);
    if (_host) _host->session().laidOut();
}

- (void)viewDidAppear {
    [super viewDidAppear];
    // The window's screen sizes a locked width or height
    if (self.view.window != _observedWindow) {
        if (_observedWindow) {
            [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidChangeScreenNotification
                                                          object:_observedWindow];
            [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidChangeOcclusionStateNotification
                                                          object:_observedWindow];
        }
        _observedWindow = self.view.window;
        if (_observedWindow) {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
                                                         name:NSWindowDidChangeScreenNotification object:_observedWindow];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(occlusionChanged:)
                                                         name:NSWindowDidChangeOcclusionStateNotification
                                                       object:_observedWindow];
        }
    }
    _host->session().appeared();
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    if (_host) _host->session().disappeared();
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _host.reset();          // before the view and the window it uses
    [_positionTimer invalidate];
}

- (void)screenChanged:(NSNotification *)notification {
    _host->session().screenChanged();
}

- (void)occlusionChanged:(NSNotification *)notification {
    _host->session().uncovered();
}

// Someone can see it: not hidden, and its window not covered by others
- (BOOL)isInSight {
    NSWindow *window = self.view.window;
    return window && !self.view.isHiddenOrHasHiddenAncestor && (window.occlusionState & NSWindowOcclusionStateVisible) != 0;
}

#pragma mark - The Session's Panel

- (void)pinAppearance:(NSAppearanceName)name {
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)showBlur:(BOOL)on {
    if (on == (_glassEffectView != nil)) return;

    if (on) {
        _glassEffectView = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
        _glassEffectView.material = NSVisualEffectMaterialSidebar;
        _glassEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _glassEffectView.state = NSVisualEffectStateActive;
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:self.waveformView];
    } else {
        [_glassEffectView removeFromSuperview];
        _glassEffectView = nil;
    }
}

- (CGFloat)screenLength:(Side)side {
    NSScreen *screen = self.view.window.screen ?: NSScreen.mainScreen;
    if (!screen) return 0;
    return side == Side::Width ? screen.frame.size.width : screen.frame.size.height;
}

- (void)holdLength:(Side)side points:(CGFloat)points {
    NSLayoutConstraint *__strong &held = side == Side::Width ? _heldWidth : _heldHeight;
    if (!held) {
        held = [side == Side::Width ? self.view.widthAnchor : self.view.heightAnchor constraintEqualToConstant:points];
        held.priority = NSLayoutPriorityRequired;
        held.active = YES;
    }
    held.constant = points;
}

- (void)freeLength:(Side)side {
    NSLayoutConstraint *__strong &held = side == Side::Width ? _heldWidth : _heldHeight;
    held.active = NO;
    held = nil;
}

// Slow: a design runs its own clock and only needs correcting
- (void)startPositionTimerSlow:(BOOL)slow {
    [_positionTimer invalidate];

    // Use block-based timer with weak self to avoid retain cycle
    __weak typeof(self) weakSelf = self;
    _positionTimer = [NSTimer scheduledTimerWithTimeInterval:slow ? 0.1 : 1.0/60.0
                                                     repeats:YES
                                                       block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            [timer invalidate];
            return;
        }
        @autoreleasepool {
            strongSelf->_host->session().checkPosition();
        }
    }];

    if (slow) _positionTimer.tolerance = 0.02;

    // Add to common run loop modes for smooth updates during UI interaction
    [[NSRunLoop currentRunLoop] addTimer:_positionTimer forMode:NSRunLoopCommonModes];
}

- (void)stopPositionTimer {
    [_positionTimer invalidate];
    _positionTimer = nil;
}

// show_preferences switches the page of an open window but leaves it behind others
- (void)raisePreferences {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSWindow *window in NSApp.windows) {
            if (window.isVisible && [window.title rangeOfString:@"Preferences" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [window makeKeyAndOrderFront:nil];
                break;
            }
        }
        [NSApp activateIgnoringOtherApps:YES];
    });
}

#pragma mark - WaveformSeekbarViewDelegate

- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time {
    _host->seek(time);
}

- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view {
    return _host->playbackTime();
}

// The view may still say something while the host is made or gone
- (void)waveformSeekbarView:(WaveformSeekbarView *)view willSeekToTime:(double)time {
    if (_host) _host->session().willSeek(time);
}

- (void)waveformSeekbarView:(WaveformSeekbarView *)view mouseAt:(NSPoint)point inside:(BOOL)inside {
    if (_host) _host->session().mouseAt(inside ? std::optional(jl::point(point)) : std::nullopt);
}

- (void)waveformSeekbarViewColorsChanged:(WaveformSeekbarView *)view {
    if (_host) _host->session().coloursChanged();
}

- (void)waveformSeekbarViewRequestsContextMenu:(WaveformSeekbarView *)view atPoint:(NSPoint)point {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(_host->session().contextMenu(), [weakSelf](int item) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) strongSelf->_host->session().chosen(item);
    });
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

@end
