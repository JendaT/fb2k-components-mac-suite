//
//  LevelMeterController.mm
//  foo_jl_levelmeter_mac
//

#import "LevelMeterController.h"
#include "../../../../shared/PixelSnap.h"
#include "levelmeter/LevelMeterConfig.h"
#include "levelmeter/fb2k/MeterHost.h"
#include "levelmeter/fb2k/MeterSource.h"
#include <memory>
#include <vector>
#include <algorithm>

using namespace jl::levelmeter;

@interface LevelMeterController () {
    std::unique_ptr<MeterSource> _source;
    std::unique_ptr<meter::MeterEngine> _engine;
    std::vector<float> _lr;
    CFTimeInterval _lastTick;
    BOOL _restShown;   // the settled picture is on screen
    double _restDb;    // the display shows no level at or below this
    NSTimer *_timer;
    NSVisualEffectView *_glassEffectView;
    jl::SettingsChanged::Token _settingsToken;
    jl::ObserverList<>::Token _newTrackToken, _quitToken;
}
@property (nonatomic, readwrite) LevelMeterView *meterView;
- (void)shutdownForQuit;
@end

@implementation LevelMeterController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _source = std::make_unique<MeterSource>();
        _engine = std::make_unique<meter::MeterEngine>();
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

    [self applySettings];

    __weak typeof(self) weakSelf = self;
    _settingsToken = settingsChanged().add([weakSelf](const jl::SettingsChange &) { [weakSelf applySettings]; });
    _newTrackToken = newTrack().add([weakSelf] { [weakSelf handleNewTrack]; });
    _quitToken = quitting().add([weakSelf] { [weakSelf shutdownForQuit]; });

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
    _source->hide();
}

- (void)shutdownForQuit {
    [self stopTimer];
    _source->release();
}

- (void)dealloc {
    [self stopTimer];
}

#pragma mark - Settings

- (void)applySettings {
    _engine->configure(loadEngineSettings(settings()));
    _restDb = loadDisplaySettings(settings(), true).restDb();
    [self updateColorMode];
    [self.meterView reloadSettings];
    [self updateGlassBackground];
    [self.meterView showSnapshot:_engine->snapshot()];
}

- (void)handleNewTrack {
    if (getConfigBool(settings(), kKeyResetOnTrack, kDefaultResetOnTrack)) _engine->resetLoudness();
    // Maxima, hold markers and clip lights start fresh for the new track.
    if (getConfigBool(settings(), kKeyResetPeaksOnTrack, kDefaultResetPeaksOnTrack)) _engine->resetPeaks();
    [self.meterView showSnapshot:_engine->snapshot()];
}

// Light or Dark pins the panel's appearance, so the glass and any system
// colours match the colour set the meter draws; System leaves foobar2000's
- (void)updateColorMode {
    NSAppearanceName name = nil;
    switch (getColorMode(settings())) {
        case ColorModeLight: name = NSAppearanceNameAqua; break;
        case ColorModeDark: name = NSAppearanceNameDarkAqua; break;
        default: break;
    }
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

- (void)updateGlassBackground {
    BOOL glass = getConfigBool(settings(), kKeyGlass, kDefaultGlass);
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
    if (isQuitting()) return;
    _lastTick = CACurrentMediaTime();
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
        if (isQuitting()) { [self stopTimer]; return; }
        // Measure whenever the view is in a window, even one that is
        // covered or minimised, so the integrated loudness misses nothing.
        if (!self.view.window) return;
        JLPixelSnapContent(self.view, self.meterView);

        const CFTimeInterval now = CACurrentMediaTime();
        const double dt = std::min(std::max(now - _lastTick, 0.0), 0.25);
        _lastTick = now;

        double sampleRate = 0;
        int channels = 2;
        const bool live = _source->pull(_lr, sampleRate, channels);
        const size_t frames = live ? _lr.size() / 2 : 0;
        if (frames > 0) {
            _engine->process(_lr.data(), frames, sampleRate, channels);
        } else if (_engine->settled(_restDb)) {
            // Everything has fallen back: nothing left to measure, and
            // once that picture is on screen, nothing to animate.
            if (_restShown) return;
        } else {
            _engine->idle(dt);
        }
        _engine->advance(dt);

        if (self.view.isHiddenOrHasHiddenAncestor) return;
        if (!(self.view.window.occlusionState & NSWindowOcclusionStateVisible)) return;
        [self.meterView showSnapshot:_engine->snapshot()];
        _restShown = _engine->settled(_restDb);
    }
}

#pragma mark - LevelMeterViewDelegate

- (void)levelMeterViewResetPeaks:(LevelMeterView *)view {
    _engine->resetPeaks();
    [self.meterView showSnapshot:_engine->snapshot()];
}

- (void)levelMeterViewResetLoudness:(LevelMeterView *)view {
    _engine->resetLoudness();
    [self.meterView showSnapshot:_engine->snapshot()];
}

- (void)levelMeterViewRequestsContextMenu:(LevelMeterView *)view atPoint:(NSPoint)point {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Level Meter"];

    auto add = [&](NSString *title, SEL action, NSInteger tag, BOOL checked) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
        item.target = self;
        item.tag = tag;
        item.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
        return item;
    };

    add(@"Reset Peaks", @selector(menuResetPeaks:), 0, NO);
    add(@"Reset Loudness", @selector(menuResetLoudness:), 0, NO);
    [menu addItem:[NSMenuItem separatorItem]];
    const int style = getConfigIntClamped(settings(), kKeyStyle, kDefaultStyle, 0, 1);
    add(@"Digital", @selector(menuSetStyle:), (NSInteger)meter::MeterStyle::Digital, style == (int)meter::MeterStyle::Digital);
    add(@"Analog VU", @selector(menuSetStyle:), (NSInteger)meter::MeterStyle::Analog, style == (int)meter::MeterStyle::Analog);
    [menu addItem:[NSMenuItem separatorItem]];
    add(@"Preferences...", @selector(menuShowPreferences:), 0, NO);
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)menuResetPeaks:(NSMenuItem *)sender {
    [self levelMeterViewResetPeaks:self.meterView];
}

- (void)menuResetLoudness:(NSMenuItem *)sender {
    [self levelMeterViewResetLoudness:self.meterView];
}

- (void)menuSetStyle:(NSMenuItem *)sender {
    setConfigInt(settings(), kKeyStyle, sender.tag);
    settingsChanged().notify({});
}

- (void)menuShowPreferences:(NSMenuItem *)sender {
    showPreferences();
}

@end
