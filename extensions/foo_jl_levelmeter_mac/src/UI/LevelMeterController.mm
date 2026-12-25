//
//  LevelMeterController.mm
//  foo_jl_levelmeter_mac
//

#import "LevelMeterController.h"
#include "../../../../shared/PixelSnap.h"
#include "Bridge.h"
#include "levelmeter/fb2k/MeterPanel.h"
#include <memory>

using namespace jl::levelmeter;

@interface LevelMeterController () {
    std::unique_ptr<MeterPanel> _panel;
    NSTimer *_timer;
    NSVisualEffectView *_glassEffectView;
}
@property (nonatomic, readwrite) LevelMeterView *meterView;
@end

@implementation LevelMeterController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        __weak typeof(self) weakSelf = self;
        _panel = std::make_unique<MeterPanel>(MeterPanel::Window{
            .settingsChanged = [weakSelf] { [weakSelf settingsChanged]; },
            .show = [weakSelf](const Snapshot &snapshot) { [weakSelf.meterView showSnapshot:snapshot]; },
            .stopTimer = [weakSelf] { [weakSelf stopTimer]; },
        });
    }
    return self;
}

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 240, 320)];
    container.wantsLayer = YES;
    container.layer.cornerRadius = 6.0;
    container.layer.masksToBounds = YES;

    LevelMeterView *view = [[LevelMeterView alloc] initWithFrame:container.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.delegate = self;
    self.meterView = view;

    [container addSubview:view];
    self.view = container;

    [self updateGlassBackground];
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.meterView);
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [self.view.widthAnchor constraintGreaterThanOrEqualToConstant:40],
        [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:30]
    ]];

    _panel->open();

    // Start now as well: appearance callbacks are not guaranteed for a view
    // hosted inside the foobar2000 layout. tick guards on the window.
    [self startTimer];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    [self startTimer];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [self stopTimer];
    _panel->hide();
}

- (void)dealloc {
    [self stopTimer];
}

#pragma mark - Settings

- (void)settingsChanged {
    [self updateColorMode];
    [self.meterView reloadSettings];
    [self updateGlassBackground];
}

// Light or Dark pins the panel's appearance, so the glass and any system
// colours match the colour set the meter draws; System leaves foobar2000's
- (void)updateColorMode {
    const std::optional<bool> dark = pinnedDark(settings());
    NSAppearanceName name = !dark ? nil : *dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)updateGlassBackground {
    BOOL glass = hasGlass(settings());
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
        _glassEffectView = [[NSVisualEffectView alloc] initWithFrame:self.view.bounds];
        _glassEffectView.material = NSVisualEffectMaterialSidebar;
        _glassEffectView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _glassEffectView.state = NSVisualEffectStateActive;
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:self.meterView];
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
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60.0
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
}

- (void)tick {
    @autoreleasepool {
        NSWindow *window = self.view.window;
        if (!window) return;
        JLPixelSnapContent(self.view, self.meterView);
        const bool visible = !self.view.isHiddenOrHasHiddenAncestor && (window.occlusionState & NSWindowOcclusionStateVisible);
        _panel->tick(CACurrentMediaTime(), visible);
    }
}

#pragma mark - LevelMeterViewDelegate

- (BOOL)levelMeterView:(LevelMeterView *)view clicked:(HitArea)area {
    return _panel->click(area);
}

- (void)levelMeterViewRequestsContextMenu:(LevelMeterView *)view atPoint:(NSPoint)point {
    __weak typeof(self) weakSelf = self;
    NSMenu *menu = jl::menu(_panel->menu(), [weakSelf](int command) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self) self->_panel->choose(command);
    });
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

@end
