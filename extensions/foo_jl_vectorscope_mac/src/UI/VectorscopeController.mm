//
//  VectorscopeController.mm
//  foo_jl_vectorscope_mac
//

#import "VectorscopeController.h"
#include "../../../../shared/PixelSnap.h"
#include "vectorscope/fb2k/ScopePanel.h"
#include "Bridge.h"
#include "Services.h"
#include <memory>

using namespace jl::vectorscope;

@interface VectorscopeController () {
    std::unique_ptr<ScopePanel> _panel;
    NSTimer *_timer;
    NSVisualEffectView *_glassEffectView;
}
@property (nonatomic, readwrite) VectorscopeView *scopeView;
@end

@implementation VectorscopeController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        __weak typeof(self) weakSelf = self;
        _panel = std::make_unique<ScopePanel>(jl::makeClock(), ScopePanel::Window{
            .settingsChanged = [weakSelf] { [weakSelf settingsChanged]; },
            .stopTimer = [weakSelf] { [weakSelf stopTimer]; },
        });
    }
    return self;
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 260)];
    container.wantsLayer = YES;
    container.layer.cornerRadius = 6.0;
    container.layer.masksToBounds = YES;

    VectorscopeView *view = [[VectorscopeView alloc] initWithFrame:container.bounds engine:_panel->engine()];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.delegate = self;
    self.scopeView = view;

    [container addSubview:view];
    self.view = container;

    [self updateGlassBackground];
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.scopeView);
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.view.widthAnchor constraintGreaterThanOrEqualToConstant:scope_layout::kMinPanelSide],
        [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:scope_layout::kMinPanelSide]
    ]];

    _panel->open();

    // Start now as well: appearance callbacks are not guaranteed for a view
    // hosted inside the foobar2000 layout. tick guards on window visibility.
    [self startTimer];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self startTimer];
}

// Hidden (a page or tab switch, a folded pane) or the window ordered out:
// stop drawing and clear what is shown, but keep the stream. A new stream has
// no audio for the first seconds of playback (ScopeSource.h), which was the
// delay before the trace moved each time the panel was shown again.
- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    [self.scopeView show:_panel->hides()];
}

- (void)dealloc {
    [self stopTimer];
}

#pragma mark - Settings

- (void)settingsChanged {
    [self.scopeView settingsChanged];
    [self updateColorMode];
    [self updateGlassBackground];
}

// Light mode or Dark mode pins the panel's appearance, so the system colours
// the view draws (the meter's red) and the glass follow the chosen colour
// pair; System leaves foobar2000's appearance.
- (void)updateColorMode {
    NSAppearanceName name = nil;
    switch (_panel->engine()->settings().appearance) {
        case ColorModeLight: name = NSAppearanceNameAqua; break;
        case ColorModeDark:  name = NSAppearanceNameDarkAqua; break;
        default: break;
    }
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)updateGlassBackground {
    const BOOL glass = _panel->engine()->settings().glass;
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
        _glassEffectView = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
        _glassEffectView.material = NSVisualEffectMaterialSidebar;
        _glassEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _glassEffectView.state = NSVisualEffectStateActive;
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:self.scopeView];
    } else {
        [_glassEffectView removeFromSuperview];
        _glassEffectView = nil;
    }
}

#pragma mark - Timer

- (void)startTimer {
    [self stopTimer];
    if (!_panel->start(CACurrentMediaTime())) return;
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / FrameTiming::kFramesPerSecond
                                             repeats:YES
                                               block:^(NSTimer *t) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) { [t invalidate]; return; }
        [self tick];
    }];
    [[NSRunLoop currentRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)stopTimer {
    [_timer invalidate];
    _timer = nil;
    _panel->stop();
}

- (void)tick {
    @autoreleasepool {
        const BOOL visible = self.view.window && !self.view.isHiddenOrHasHiddenAncestor;
        if (visible) JLPixelSnapContent(self.view, self.scopeView);
        [self.scopeView show:_panel->tick(CACurrentMediaTime(), visible)];
    }
}

#pragma mark - VectorscopeViewDelegate

- (void)vectorscopeViewDidMoveToWindow:(VectorscopeView *)view {
    // At quit on_quit has released the streams; creating one now would throw
    // exception_service_not_found when the core tears down.
    if (_panel->quitting()) { [self stopTimer]; return; }
    if (view.window) {
        // Hidden or not: by the time a hidden page or folded pane is shown,
        // the stream has its audio.
        _panel->entersWindow();
        if (!view.isHiddenOrHasHiddenAncestor) [self startTimer];
    } else {
        [self stopTimer];
        [view show:_panel->leavesWindow()];
    }
}

// viewDidAppear starts the timer too; this covers a panel that was hidden
// when it entered the window, should the host not send appearance callbacks.
- (void)vectorscopeViewDidUnhide:(VectorscopeView *)view {
    if (_panel->quitting() || _timer) return;
    if (!view.window || view.isHiddenOrHasHiddenAncestor) return;
    [self startTimer];
}

- (void)vectorscopeViewRequestsContextMenu:(VectorscopeView *)view atPoint:(NSPoint)point {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(ScopePanel::menu(), [weakSelf](int command) { [weakSelf runCommand:command]; });
    menu.title = @"Vectorscope";
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)runCommand:(int)command { _panel->choose(command); }

@end
