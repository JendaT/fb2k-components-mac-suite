//
//  WaveformSeekbarController.mm
//  foo_wave_seekbar_mac
//
//  View controller for the waveform seekbar UI element
//

#import "WaveformSeekbarController.h"
#include "../../../../shared/PixelSnap.h"
#import "WaveformSeekbarView.h"
#import "../Integration/PlaybackCallback.h"
#import "../Core/WaveformService.h"
#import "../Core/WaveformData.h"
#import "../Core/ConfigHelper.h"
#import "../Core/WaveformConfig.h"
#include "../Core/WaveformGeometry.h"
#include "../Core/PhraseMarkers.h"
#include "../Core/ShellHostParams.h"
#include "../../../../shared/jl_beatgrid_api.h"
#include "../Integration/BeatLoop.h"
#import "GpuWaveView.h"
#include "DesignSettings.h"
#include "../Integration/GpuLiveData.h"
#include <cmath>
#include <memory>

@class WaveformSeekbarController;

// BPM Analyzer stored a grid: forwarded to the controller on the main thread
class SeekbarGridNotify : public jl_beatgrid_notify {
public:
    __weak WaveformSeekbarController *owner = nil;
    void on_ready(const metadb_handle_ptr &item) override;
};

@interface WaveformSeekbarController () {
    metadb_handle_ptr _currentTrack;
    NSTimer *_positionTimer;
    BOOL _isPaused;
    std::unique_ptr<WaveformData> _storedWaveform;  // We own this copy
    std::shared_ptr<const WaveformDetail> _detail;  // Its fine detail for deep zoom, when there is one
    ListenerId _detailListenerId;
    jl_beatgrid::ptr _grids;                        // BPM Analyzer's beat grids; null when not installed
    service_ptr_t<SeekbarGridNotify> _gridNotify;
    std::shared_ptr<waveseek::PhraseGrid> _phraseGrid;   // the current track's, for phrase markers
    NSLayoutConstraint *_widthConstraint;           // Current width constraint
    NSLayoutConstraint *_heightConstraint;          // Current height constraint
    BOOL _widthLocked;                              // Track if width is locked
    BOOL _heightLocked;                             // Track if height is locked
    ListenerId _waveformListenerId;                 // For safe listener removal
    NSVisualEffectView *_glassEffectView;           // Blur background when glass mode is on
    __weak NSWindow *_observedWindow;               // whose screen changes resize a locked width or height
    NSTimer *_analysisWatchdog;                     // Breaks a stuck "Analyzing..." state
    int _analysisRetries;                           // Re-requests already spent on this track
    // Where the host shows the seekbar and how, from init (before loadView);
    // a settings reload never writes them
    waveseek_host::HostSlot _hostSlot;
    waveseek_host::SlotPresentation _host;
    // A GPU design under the seekbar view, when its category is chosen
    GpuWaveView *_gpuView;
    const waveseek::gpu::Design *_design;           // chosen and usable; null: Classic
    std::string _failedDesign;                      // could not be drawn: Classic until another is chosen
    std::shared_ptr<const waveseek::gpu::TrackFeatures> _features;   // the current track's
    BOOL _featuresFailed;                           // this track has none: Classic for it
    ListenerId _featuresListenerId;
    std::unique_ptr<waveseek::gpu::LiveData> _liveData;
    BOOL _quitting;
}

@property (nonatomic, readwrite) WaveformSeekbarView *waveformView;
- (void)beatgridReady:(const metadb_handle_ptr &)item;

@end

@implementation WaveformSeekbarController

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary *)parameters {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _isPaused = NO;
        _hostSlot = waveseek_host::fromParameters(parameters);
        _host = waveseek_host::presentationFor(_hostSlot);
        if (waveseek_host::inShell(_hostSlot)) {
            const char *slot = _hostSlot == waveseek_host::HostSlot::ShellBar ? "bar (compact)"
                             : _hostSlot == waveseek_host::HostSlot::ShellTop ? "top (large)" : "other";
            FB2K_console_formatter() << "[WaveSeek] JL Shell slot: " << slot;
        }
    }
    return self;
}

- (void)loadView {
    // Container hosts an optional blur view behind the waveform (glass mode).
    // In a JL Shell slot it clips nothing: the shell's panel has the corners.
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 80)];
    container.wantsLayer = YES;
    container.layer.cornerRadius = _host.containerRadius;
    container.layer.masksToBounds = _host.containerRadius > 0.0;

    // Create the waveform view programmatically
    WaveformSeekbarView *view = [[WaveformSeekbarView alloc] initWithFrame:container.bounds];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.delegate = self;  // Set delegate for context menu events
    if (waveseek_host::inShell(_hostSlot)) [view setHostPresentation:_host];
    self.waveformView = view;

    [container addSubview:view];
    self.view = container;

    [self updateColorMode];
    [self updateDesign];
    [self updateGlassBackground];
}

// Light or Dark pins the panel's appearance, so the colours, the overlays'
// text and the glass all follow it; System leaves foobar2000's. In a JL Shell
// slot the stored choice is ignored (kept for classic layouts): the seekbar
// follows the shell's window, so it never draws dark colours on a light bar.
- (void)updateColorMode {
    using namespace waveform_config;
    NSAppearanceName name = nil;
    const int64_t mode = _host.colourPin == waveseek_host::ColourPin::Honour
                             ? getConfigInt(kKeyColorMode, kDefaultColorMode) : ColorModeSystem;
    switch (mode) {
        case ColorModeLight: name = NSAppearanceNameAqua; break;
        case ColorModeDark: name = NSAppearanceNameDarkAqua; break;
        default: break;
    }
    if ([self.view.appearance.name isEqualToString:name] || (!name && !self.view.appearance)) return;
    self.view.appearance = name ? [NSAppearance appearanceNamed:name] : nil;
}

// In a JL Shell slot there is no blur of its own: the shell's surface shows through
- (void)updateGlassBackground {
    using namespace waveform_config;
    BOOL glass = !self.waveformView.designActive && _host.ownBlur && getConfigBool(kKeyGlassBackground, kDefaultGlassBackground);
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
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

- (void)handleSettingsChanged:(NSNotification *)notification {
    [self updateColorMode];
    [self updateDesign];
    [self updateGlassBackground];
    [self applyLockedSize];   // following the screen switched on or off
    // The mixer's gapless loop needs its DSP in the playback chain, and a
    // short output buffer for changes to be heard at once
    [self applyMixerAudio];
    // Phrase markers or beat-synced animation switched on or off
    if (![self wantsBeatGrid]) [self dropPhraseGrid];
    else if (!_phraseGrid) [self fetchPhraseGrid];
    // The fine detail switched on or off
    if (!WaveformService::detailEnabled()) {
        [self dropDetail];
    } else if (!_design && !_detail && _storedWaveform && _currentTrack.is_valid()) {
        getWaveformService().requestDetail(_currentTrack);
    }
}

#pragma mark - GPU Design

// The chosen design, or Classic: from the settings, the track (no features:
// Classic for it) and whether the design could be drawn
- (void)updateDesign {
    using namespace waveseek::gpu;
    if (_quitting) return;
    const Design *chosen = storedDesign(storedCategory());
    if (chosen && chosen->slug != _failedDesign) {
        _failedDesign.clear();
        std::string reason;
        if (!sharedDevice(&reason)) {
            _failedDesign = chosen->slug;
            FB2K_console_formatter() << "[WaveSeek] " << chosen->title.c_str() << " can't be drawn on this Mac, "
                                        "drawing Classic: " << reason.c_str();
        }
    }
    _design = chosen && _failedDesign.empty() ? chosen : nullptr;
    // For all seekbars: one that failed must not stop the others' analysis
    WaveformService::featuresWanted(chosen && sharedDevice(nullptr));

    if (!_design) {
        [_gpuView shutdown];
        [_gpuView removeFromSuperview];
        _gpuView = nil;
        _liveData.reset();
        [self showDesign];
        return;
    }
    if (!_gpuView) {
        _liveData = std::make_unique<LiveData>();
        _gpuView = [[GpuWaveView alloc] initWithFrame:self.view.bounds];
        [self.view addSubview:_gpuView positioned:NSWindowBelow relativeTo:self.waveformView];
        __weak typeof(self) weakSelf = self;
        _gpuView.onFailure = ^(NSString *message) {
            [weakSelf designFailed:message];
        };
        _gpuView.liveData = ^BOOL(float *bands, float *stereo) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            return strongSelf && strongSelf->_liveData && strongSelf->_liveData->read(bands, stereo);
        };
        [self waveformSeekbarViewColorsChanged:self.waveformView];
        [_gpuView setFeatures:_features];
    }
    [_gpuView setDesign:_design->slug params:storedParams(*_design)];
    // The waveform's own scan brings them when it is still running
    if (!_features && !_featuresFailed && _storedWaveform && _currentTrack.is_valid()) {
        getWaveformService().requestFeatures(_currentTrack);
    }
    [self showDesign];
}

// The design takes the view while a track is there that has features, or may get them
- (void)showDesign {
    const BOOL track = _currentTrack.is_valid() && self.waveformView.trackDuration > 0.0;
    const BOOL active = _design && track && !_featuresFailed;
    const BOOL changed = self.waveformView.designActive != active;
    _gpuView.hidden = !active;
    self.waveformView.designActive = active;
    self.waveformView.designWaiting = active && !_features;
    if (active) {
        [self placeDesign];
        [self updateDesignGrid];
        _gpuView.trackDuration = self.waveformView.trackDuration;
        [_gpuView setPosition:self.waveformView.playbackPosition * self.waveformView.trackDuration
                      playing:self.waveformView.playing];
    }
    if (changed) {
        [self updateGlassBackground];
        [self.waveformView refreshDisplay];
        // The zoom's fine detail is Classic's
        if (!active && !_detail && _storedWaveform && _currentTrack.is_valid() && WaveformService::detailEnabled()) {
            getWaveformService().requestDetail(_currentTrack);
        }
    }
}

// Where the waveform is, so the design's cursor is where clicks and markers are
- (void)placeDesign {
    if (!_gpuView) return;
    // On whole pixels: the ruler's height needn't be
    const NSRect frame = [self.view backingAlignedRect:[self.view convertRect:self.waveformView.designRect
                                                                     fromView:self.waveformView]
                                               options:NSAlignAllEdgesNearest];
    if (!NSEqualRects(frame, _gpuView.frame)) _gpuView.frame = frame;
}

- (void)designFailed:(NSString *)message {
    if (!_design) return;
    FB2K_console_formatter() << "[WaveSeek] " << _design->title.c_str() << " can't be drawn, drawing Classic: "
                             << message.UTF8String;
    _failedDesign = _design->slug;
    [self updateDesign];
    [self updateGlassBackground];
}

- (void)updateFeatures:(std::shared_ptr<const waveseek::gpu::TrackFeatures>)features {
    if (features && !features->isValid()) features = nullptr;
    if (!features && _features) return;
    _features = features;
    _featuresFailed = !features;
    if (!features && _design) {
        FB2K_console_formatter() << "[WaveSeek] No analysis for the design for this track, drawing Classic";
    }
    [_gpuView setFeatures:_features];
    [self showDesign];
}

- (void)dropFeatures {
    _features.reset();
    _featuresFailed = NO;
    [_gpuView setFeatures:nullptr];
}

// BPM Analyzer's tempo when it has a grid (none is asked for), else the analysis' own
- (void)updateDesignGrid {
    if (!_gpuView) return;
    double bpm = 0.0, anchor = 0.0;
    if (_phraseGrid) {
        bpm = _phraseGrid->summary.bpm;
        anchor = _phraseGrid->summary.anchor_seconds;
    } else if (_grids.is_valid() && _currentTrack.is_valid() && _grids->get_status(_currentTrack) == jl_beatgrid::ready) {
        waveseek::PhraseGrid grid;
        pfc::array_t<jl_beat_region> regions;
        pfc::array_t<jl_bar_stat> bars;
        if (_grids->get(_currentTrack, grid.summary, regions, bars)) {
            bpm = grid.summary.bpm;
            anchor = grid.summary.anchor_seconds;
        }
    }
    [_gpuView setBeatGridBpm:bpm > 0.0 ? bpm : 0.0 anchor:anchor];
}

- (void)waveformSeekbarView:(WaveformSeekbarView *)view willSeekToTime:(double)time {
    [_gpuView seekFrom:view.playbackPosition * view.trackDuration to:time];
}

- (void)waveformSeekbarView:(WaveformSeekbarView *)view mouseAt:(NSPoint)point inside:(BOOL)inside {
    if (inside) [_gpuView setMousePoint:[_gpuView convertPoint:point fromView:view]];
    else [_gpuView clearMouse];
}

- (void)waveformSeekbarViewColorsChanged:(WaveformSeekbarView *)view {
    if (_gpuView) [_gpuView setBackgroundColor:view.backgroundColor waveColor:view.waveformColor highlightColor:nil];
}

// foobar2000 quits: nothing may use the GPU or make a visualisation stream after this
- (void)handleQuit {
    _quitting = YES;
    _design = nullptr;
    [_gpuView shutdown];
    if (_liveData) _liveData->shutdown();
}

#pragma mark - Beat Grid

// The grid is wanted for phrase markers, beat jumps and loops, and for
// animated cursor effects synced to the beat
- (BOOL)wantsBeatGrid {
    using namespace waveform_config;
    if (getConfigBool(kKeyPhraseMarkers, kDefaultPhraseMarkers)) return YES;
    if (getConfigInt(kKeyControlsMode, kDefaultControlsMode) == ControlsMixer) return YES;
    if (!getConfigBool(kKeyBpmSync, kDefaultBpmSync) || !getConfigBool(kKeyShadePlayedPortion, kDefaultShadePlayedPortion)) {
        return NO;
    }
    return cursorEffectSyncsToBeat(cursorEffectFromStored(getConfigInt(kKeyCursorEffect, kDefaultCursorEffect)));
}

// The current track's grid from BPM Analyzer when it is wanted:
// fetched when stored, else asked for (urgent: it is playing). Called once
// the seekbar's own scan of the track is done, so the decodes don't compete.
- (void)fetchPhraseGrid {
    if (!_grids.is_valid() || !_currentTrack.is_valid() || !_storedWaveform || ![self wantsBeatGrid]) return;
    switch (_grids->get_status(_currentTrack)) {
        case jl_beatgrid::ready: {
            auto grid = std::make_shared<waveseek::PhraseGrid>();
            pfc::array_t<jl_beat_region> regions;
            pfc::array_t<jl_bar_stat> bars;
            if (!_grids->get(_currentTrack, grid->summary, regions, bars)) return;
            grid->regions.assign(regions.get_ptr(), regions.get_ptr() + regions.get_size());
            grid->bars.assign(bars.get_ptr(), bars.get_ptr() + bars.get_size());
            // Section by section, for markers that follow a new grid
            pfc::array_t<jl_grid_section> sections;
            pfc::array_t<jl_bar_stat> sectionBars;
            if (_grids->get_sections(_currentTrack, sections, sectionBars)) {
                grid->sections.assign(sections.get_ptr(), sections.get_ptr() + sections.get_size());
                grid->sectionBars.assign(sectionBars.get_ptr(), sectionBars.get_ptr() + sectionBars.get_size());
            }
            // The view takes the new grid before the old one is released
            self.waveformView.phraseGrid = grid.get();
            _phraseGrid = grid;
            [self updateDesignGrid];
            FB2K_console_formatter() << "[WaveSeek] Beat grid: " << pfc::format_float(grid->summary.bpm, 0, 2) << " BPM, "
                                     << grid->bars.size() << " bars, "
                                     << (grid->sections.empty() ? 1 : grid->sections.size()) << " grid(s)";
            break;
        }
        case jl_beatgrid::not_analysed:
            _grids->request(_currentTrack, true);
            FB2K_console_formatter() << "[WaveSeek] Beat grid: asked BPM Analyzer for this track";
            break;
        case jl_beatgrid::unavailable:
            FB2K_console_formatter() << "[WaveSeek] Beat grid: none for this track (no steady beat, or analysis failed)";
            break;
        default:   // queued or analysing: on_ready follows
            break;
    }
}

- (void)beatgridReady:(const metadb_handle_ptr &)item {
    if (_currentTrack.is_valid() && item.is_valid() && _currentTrack->get_location() == item->get_location()) {
        [self fetchPhraseGrid];
        [self updateDesignGrid];
    }
}

- (void)dropPhraseGrid {
    self.waveformView.phraseGrid = nullptr;
    _phraseGrid.reset();
}

// The view stops pointing at the detail before it is released
- (void)dropDetail {
    if (!_detail) return;
    self.waveformView.waveformDetail = nullptr;
    _detail.reset();
    [self.waveformView refreshDisplay];
}

// The host may place the panel between pixels; keep the drawing on whole ones.
- (void)viewDidLayout {
    [super viewDidLayout];
    JLPixelSnapContent(self.view, self.waveformView);
    [self placeDesign];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Minimum size for the UI element; a JL Shell slot sizes it instead
    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (_host.requiredMinSize) {
        [NSLayoutConstraint activateConstraints:@[
            [self.view.widthAnchor constraintGreaterThanOrEqualToConstant:100],
            [self.view.heightAnchor constraintGreaterThanOrEqualToConstant:40]
        ]];
    }

    // Restore a locked width and height (sized for the screen once the view
    // is in a window). A JL Shell slot ignores the stored locks.
    using namespace waveform_config;
    if (_host.honourLocks && getConfigBool(kKeyLockWidth, false) && getConfigInt(kKeyLockedWidth, 400) >= kMinLockedWidth) {
        _widthLocked = YES;
        _widthConstraint = [self.view.widthAnchor constraintEqualToConstant:[self lockedLength:YES]];
        _widthConstraint.priority = NSLayoutPriorityRequired;
        _widthConstraint.active = YES;
    }
    if (_host.honourLocks && getConfigBool(kKeyLockHeight, false) && getConfigInt(kKeyLockedHeight, 80) >= kMinLockedHeight) {
        _heightLocked = YES;
        _heightConstraint = [self.view.heightAnchor constraintEqualToConstant:[self lockedLength:NO]];
        _heightConstraint.priority = NSLayoutPriorityRequired;
        _heightConstraint.active = YES;
    }
    // Another display, or its resolution changed
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
                                                 name:NSApplicationDidChangeScreenParametersNotification object:nil];

    [self applyMixerAudio];

    // Register for playback callbacks
    PlaybackCallbackManager::instance().registerController(self);

    // Observe settings changes for glass background toggle without restart
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:@"WaveformSeekbarSettingsChanged"
                                               object:nil];

    // Register for waveform ready notifications (store ID for safe removal)
    __weak typeof(self) weakSelf = self;
    _waveformListenerId = getWaveformService().addListener([weakSelf](const metadb_handle_ptr& track, const WaveformData* waveform) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;

        // Check if this is the current track
        if (strongSelf->_currentTrack.is_valid() && track.is_valid() &&
            strongSelf->_currentTrack->get_location() == track->get_location()) {
            [strongSelf updateWaveformData:waveform];
        }
    });

    // BPM Analyzer's beat grids, when it is installed
    if (fb2k::std_api_try_get(_grids)) {
        _gridNotify = fb2k::service_new<SeekbarGridNotify>();
        _gridNotify->owner = self;
        _grids->add_notify(_gridNotify);
    }

    // Fine detail for deep zoom, which may come before or after the waveform
    _detailListenerId = getWaveformService().addDetailListener(
        [weakSelf](const metadb_handle_ptr& track, std::shared_ptr<const WaveformDetail> detail) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !detail || !WaveformService::detailEnabled()) return;
            if (strongSelf->_currentTrack.is_valid() && track.is_valid() &&
                strongSelf->_currentTrack->get_location() == track->get_location()) {
                // The view takes the new detail before the old one is released
                strongSelf.waveformView.waveformDetail = detail.get();
                strongSelf->_detail = detail;
                [strongSelf.waveformView refreshDisplay];
            }
        });

    // What the GPU designs draw from; gathered with the waveform or after it
    _featuresListenerId = getWaveformService().addFeaturesListener(
        [weakSelf](const metadb_handle_ptr& track, std::shared_ptr<const waveseek::gpu::TrackFeatures> features) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (strongSelf->_currentTrack.is_valid() && track.is_valid() &&
                strongSelf->_currentTrack->get_location() == track->get_location()) {
                [strongSelf updateFeatures:features];
            }
        });

    // Check if something is already playing
    [self syncWithCurrentPlayback];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    // The window's screen sizes a locked width or height
    if (self.view.window != _observedWindow) {
        if (_observedWindow) {
            [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidChangeScreenNotification
                                                          object:_observedWindow];
        }
        _observedWindow = self.view.window;
        if (_observedWindow) {
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:)
                                                         name:NSWindowDidChangeScreenNotification object:_observedWindow];
        }
    }
    [self applyLockedSize];

    // A layout change tears this element down and builds a fresh one. If the
    // scan for the current track was already in flight, its result went to the
    // controller that requested it, so this instance would sit on "Analyzing..."
    // until the next track. Re-request whenever we appear without a waveform.
    if (!_storedWaveform && !_currentTrack.is_valid()) {
        [self syncWithCurrentPlayback];
    } else if (!_storedWaveform && _currentTrack.is_valid()) {
        getWaveformService().requestWaveform(_currentTrack, nullptr);
        [self startAnalysisWatchdog];
    }
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    [self stopPositionTimer];
}

- (void)dealloc {
    [self stopPositionTimer];
    [self stopAnalysisWatchdog];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    PlaybackCallbackManager::instance().unregisterController(self);
    // Remove only our listeners from the waveform service
    getWaveformService().removeListener(_waveformListenerId);
    getWaveformService().removeDetailListener(_detailListenerId);
    getWaveformService().removeFeaturesListener(_featuresListenerId);
    [_gpuView shutdown];
    if (_grids.is_valid() && _gridNotify.is_valid()) _grids->remove_notify(_gridNotify);
}

#pragma mark - Playback State Sync

- (void)syncWithCurrentPlayback {
    try {
        auto pc = playback_control::get();
        if (!pc.is_valid()) return;

        if (pc->is_playing()) {
            metadb_handle_ptr track;
            if (pc->get_now_playing(track) && track.is_valid()) {
                file_info_impl info;
                double duration = 0;
                double bpm = 0;
                if (track->get_info_async(info)) {
                    duration = info.get_length();
                    bpm = extractBpmFromInfo(info);
                }
                [self handleNewTrack:track duration:duration bpm:bpm];

                // Sync position
                double position = pc->playback_get_position();
                [self handlePlaybackTime:position];

                // Check if paused
                [self handlePlaybackPause:pc->is_paused()];
            }
        }
    } catch (...) {
        // Ignore errors during sync
    }
}

#pragma mark - Playback Event Handlers

- (void)handleNewTrack:(metadb_handle_ptr)track duration:(double)duration bpm:(double)bpm {
    [self dropDetail];
    [self dropPhraseGrid];
    [self dropFeatures];
    _currentTrack = track;
    _isPaused = NO;
    _storedWaveform.reset();  // Clear previous waveform

    self.waveformView.trackDuration = duration;
    self.waveformView.trackBpm = bpm;  // Set BPM for animation sync
    self.waveformView.playbackPosition = 0.0;
    self.waveformView.playing = YES;
    self.waveformView.waveformData = nil;
    self.waveformView.analyzing = YES;  // Show "Analyzing..." message
    [self showDesign];

    [self.waveformView refreshDisplay];

    // Request waveform
    if (track.is_valid()) {
        _analysisRetries = 0;
        getWaveformService().requestWaveform(track, nullptr);
        [self startAnalysisWatchdog];
    }

    // Start timer for smooth position updates
    [self startPositionTimer];
}

- (void)handlePlaybackStop {
    [self dropDetail];
    [self dropPhraseGrid];
    [self dropFeatures];
    if (_liveData) _liveData->release();
    _currentTrack.release();
    _isPaused = NO;
    _storedWaveform.reset();  // Release stored waveform

    [self stopPositionTimer];
    [self stopAnalysisWatchdog];

    self.waveformView.trackDuration = 0.0;
    self.waveformView.playbackPosition = 0.0;
    self.waveformView.playing = NO;
    self.waveformView.waveformData = nil;
    [self showDesign];

    [self.waveformView refreshDisplay];
}

- (void)handleSeekToTime:(double)time {
    // The seekbar's own seek: the cursor shows where it plays from, not an
    // earlier start (a pre-roll)
    const double shown = self.waveformView.playbackPosition * self.waveformView.trackDuration;
    if ([self.waveformView ownSeekPendingFor:time]) {
        [_gpuView setPosition:shown playing:self.waveformView.playing];
        return;
    }
    if (self.waveformView.trackDuration > 0) {
        // The seekbar's own seek (a beat jump, a loop's wrap) shows already;
        // a click has told the design itself
        if (std::fabs(shown - time) < 0.1) [_gpuView jumpTo:time];
        else [_gpuView seekFrom:shown to:time];
        self.waveformView.playbackPosition = time / self.waveformView.trackDuration;
        [self.waveformView refreshDisplay];
    }
}

- (void)handlePlaybackTime:(double)time {
    time = [self.waveformView displayedTimeFor:time];
    if (self.waveformView.trackDuration > 0) {
        self.waveformView.playbackPosition = time / self.waveformView.trackDuration;
        [self.waveformView refreshDisplay];
    }
}

- (void)handlePlaybackPause:(BOOL)paused {
    _isPaused = paused;
    self.waveformView.playing = !paused;

    [_gpuView setPosition:self.waveformView.playbackPosition * self.waveformView.trackDuration playing:!paused];

    if (paused) {
        [self stopPositionTimer];
    } else {
        [self startPositionTimer];
    }
}

#pragma mark - Waveform Data

- (void)updateWaveformData:(const WaveformData *)waveform {
    self.waveformView.analyzing = NO;  // Analysis complete
    [self stopAnalysisWatchdog];

    if (!waveform || !waveform->isValid()) {
        _storedWaveform.reset();
        self.waveformView.waveformData = nil;
        if (!_features) {   // no analysis for a design either
            _featuresFailed = YES;
            [self showDesign];
        }
    } else {
        // Make a copy of the waveform data so it persists (we own this copy)
        _storedWaveform = std::make_unique<WaveformData>(*waveform);
        // Point view to our owned copy
        self.waveformView.waveformData = _storedWaveform.get();
        if (_design) {
            if (!_features && !_featuresFailed && _currentTrack.is_valid()) {
                getWaveformService().requestFeatures(_currentTrack);
            }
        } else if (!_detail && _currentTrack.is_valid() && WaveformService::detailEnabled()) {
            getWaveformService().requestDetail(_currentTrack);
        }
        if (!_phraseGrid) [self fetchPhraseGrid];
    }

    [self.waveformView refreshDisplay];
}

#pragma mark - Analysis Watchdog

// How long to wait for a result before checking whether it was lost (no scan
// running for the track). A scan still running is waited for: a long stream
// downloads as it decodes and can take minutes.
static const NSTimeInterval kAnalysisTimeout = 30.0;
static const int kAnalysisMaxRetries = 1;

- (void)startAnalysisWatchdog {
    [self stopAnalysisWatchdog];

    __weak typeof(self) weakSelf = self;
    _analysisWatchdog = [NSTimer scheduledTimerWithTimeInterval:kAnalysisTimeout
                                                        repeats:NO
                                                          block:^(NSTimer * _Nonnull timer) {
        [weakSelf handleAnalysisTimeout];
    }];
}

- (void)stopAnalysisWatchdog {
    [_analysisWatchdog invalidate];
    _analysisWatchdog = nil;
}

- (void)handleAnalysisTimeout {
    _analysisWatchdog = nil;

    if (!self.waveformView.analyzing) return;

    if (_currentTrack.is_valid() && getWaveformService().isScanning(_currentTrack)) {
        [self startAnalysisWatchdog];
        return;
    }

    if (_currentTrack.is_valid() && _analysisRetries < kAnalysisMaxRetries) {
        _analysisRetries++;
        FB2K_console_formatter() << "[WaveSeek] Analysis timed out, re-requesting waveform";
        getWaveformService().requestWaveform(_currentTrack, nullptr);
        [self startAnalysisWatchdog];
        return;
    }

    // Give up rather than latch on "Analyzing..." indefinitely
    FB2K_console_formatter() << "[WaveSeek] Analysis timed out, giving up on this track";
    [self updateWaveformData:nullptr];
}

#pragma mark - Position Timer

- (void)startPositionTimer {
    [_positionTimer invalidate];    // restarted: the view's decode-ahead goes on
    _positionTimer = nil;

    // 60 FPS for smooth animation
    // Use block-based timer with weak self to avoid retain cycle
    __weak typeof(self) weakSelf = self;
    _positionTimer = [NSTimer scheduledTimerWithTimeInterval:1.0/60.0
                                                     repeats:YES
                                                       block:^(NSTimer * _Nonnull timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            [timer invalidate];
            return;
        }
        [strongSelf updatePosition:timer];
    }];

    // Add to common run loop modes for smooth updates during UI interaction
    [[NSRunLoop currentRunLoop] addTimer:_positionTimer forMode:NSRunLoopCommonModes];
}

- (void)stopPositionTimer {
    if (_positionTimer) [self.waveformView positionChecksStopped];
    [_positionTimer invalidate];
    _positionTimer = nil;
}

- (void)updatePosition:(NSTimer *)timer {
    @autoreleasepool {
        if (_isPaused) return;
        // On whole device pixels while in sight (a beat loop below runs either way)
        if (self.view.window && !self.view.isHiddenOrHasHiddenAncestor) {
            JLPixelSnapContent(self.view, self.waveformView);
            if (self.waveformView.designActive) [self placeDesign];
        }

        try {
            auto pc = playback_control::get();
            if (pc.is_valid() && pc->is_playing() && !pc->is_paused()) {
                double position = pc->playback_get_position();
                // A beat loop keeps going while the view is out of sight
                [self.waveformView followLoopAt:position];
                position = [self.waveformView displayedTimeFor:position];
                if (!self.view.window || self.view.isHiddenOrHasHiddenAncestor) return;
                if (self.waveformView.trackDuration > 0) {
                    [_gpuView setPosition:position playing:YES];
                    double newPos = position / self.waveformView.trackDuration;

                    // Redraw once the cursor moves at least a quarter pixel (of
                    // the zoomed waveform), or the time chip reaches the next second
                    CGFloat viewWidth = self.waveformView.bounds.size.width;
                    double threshold = waveseek::positionRedrawThreshold(viewWidth) / self.waveformView.zoomFactor;
                    const double oldTime = self.waveformView.playbackPosition * self.waveformView.trackDuration;
                    const bool nextSecond = self.waveformView.showCursorTime &&
                                            std::floor(position) != std::floor(oldTime);

                    // Animated cursor effects need continuous redraw to stay smooth
                    const BOOL animatedEffect = !self.waveformView.designActive &&
                                                self.waveformView.shadePlayedPortion &&
                                                self.waveformView.playedDimming > 0 &&
                                                waveform_config::cursorEffectAnimates((int)self.waveformView.cursorEffect);

                    if (animatedEffect || nextSecond || fabs(newPos - self.waveformView.playbackPosition) > threshold) {
                        self.waveformView.playbackPosition = newPos;
                        [self.waveformView refreshDisplay];
                    }
                }
            }
        } catch (...) {
            // Ignore errors during timer update
        }
    }
}

#pragma mark - WaveformSeekbarViewDelegate

- (void)waveformSeekbarView:(WaveformSeekbarView *)view requestsSeekToTime:(double)time {
    try {
        auto pc = playback_control::get();
        if (pc.is_valid()) {
            pc->playback_seek(time);
        }
    } catch (const std::exception& e) {
        pfc::string_formatter msg;
        msg << "[WaveSeek] Seek error: " << e.what();
        console::error(msg.c_str());
    } catch (...) {
        console::error("[WaveSeek] Unknown seek error");
    }
}

- (double)waveformSeekbarViewPlaybackTime:(WaveformSeekbarView *)view {
    try {
        auto pc = playback_control::get();
        if (pc.is_valid() && pc->is_playing()) return pc->playback_get_position();
    } catch (...) {
    }
    return NAN;
}

- (void)waveformSeekbarViewRequestsContextMenu:(WaveformSeekbarView *)view atPoint:(NSPoint)point {
    FB2K_console_formatter() << "[WaveSeek] Context menu requested";

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Waveform Seekbar"];

    // The locks write global settings: not offered in a JL Shell slot, which sizes the seekbar
    if (_host.showLockItems) {
        // Lock Width menu item
        NSMenuItem *lockWidthItem = [[NSMenuItem alloc]
            initWithTitle:@"Lock Width"
            action:@selector(menuToggleLockWidth:)
            keyEquivalent:@""];
        lockWidthItem.target = self;
        lockWidthItem.state = _widthLocked ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:lockWidthItem];

        // Lock Height menu item
        NSMenuItem *lockHeightItem = [[NSMenuItem alloc]
            initWithTitle:@"Lock Height"
            action:@selector(menuToggleLockHeight:)
            keyEquivalent:@""];
        lockHeightItem.target = self;
        lockHeightItem.state = _heightLocked ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:lockHeightItem];

        [menu addItem:[NSMenuItem separatorItem]];
    }

    // Preferences menu item
    NSMenuItem *preferencesItem = [[NSMenuItem alloc]
        initWithTitle:@"Preferences..."
        action:@selector(menuShowPreferences:)
        keyEquivalent:@""];
    preferencesItem.target = self;
    [menu addItem:preferencesItem];

    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)menuShowPreferences:(NSMenuItem *)sender {
    @try {
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) {
            uiControl->show_preferences(waveform_config::guid_preferences_page);
        }
    } @catch (...) {
        console::error("[WaveSeek] Failed to open preferences");
    }
    // Already open behind other windows: show_preferences switches the page
    // but leaves it there, so bring it forward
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

#pragma mark - Mixer Audio

- (void)applyMixerAudio {
    using namespace waveform_config;
    const bool mixer = getConfigInt(kKeyControlsMode, kDefaultControlsMode) == ControlsMixer;
    beatloop::setInChain(mixer);
    beatloop::applyMixerBuffer(mixer, static_cast<int>(getConfigInt(kKeyMixerOutputBufferMs, kDefaultMixerOutputBufferMs)));
}

#pragma mark - Locked Size

// A locked width or height: the points stored when it was locked, or while
// it follows the screen, the same share of the window's screen as then
- (CGFloat)lockedLength:(BOOL)width {
    using namespace waveform_config;
    const CGFloat minimum = width ? kMinLockedWidth : kMinLockedHeight;
    const int64_t points = getConfigInt(width ? kKeyLockedWidth : kKeyLockedHeight, width ? 400 : 80);
    NSScreen *screen = self.view.window.screen ?: NSScreen.mainScreen;
    if (!getConfigBool(kKeyLockRelative, kDefaultLockRelative) || !screen) return std::max<CGFloat>(minimum, points);
    const CGFloat screenLength = width ? screen.frame.size.width : screen.frame.size.height;
    if (!(screenLength > 0)) return std::max<CGFloat>(minimum, points);
    const char *shareKey = width ? kKeyLockedWidthShare : kKeyLockedHeightShare;
    int64_t share = getConfigInt(shareKey, 0);
    if (share <= 0) {   // locked before shares were kept: its share of this screen
        share = std::llround(points / screenLength * 1e6);
        setConfigInt(shareKey, share);
    }
    return std::max<CGFloat>(minimum, std::round(share / 1e6 * screenLength));
}

- (void)applyLockedSize {
    if (_widthLocked && _widthConstraint) _widthConstraint.constant = [self lockedLength:YES];
    if (_heightLocked && _heightConstraint) _heightConstraint.constant = [self lockedLength:NO];
}

- (void)screenChanged:(NSNotification *)notification {
    [self applyLockedSize];
}

// Locks to the current length, kept in points and as a share of the screen
- (void)lockLength:(BOOL)width {
    using namespace waveform_config;
    const CGFloat length = width ? self.view.frame.size.width : self.view.frame.size.height;
    NSLayoutConstraint *__strong &constraint = width ? _widthConstraint : _heightConstraint;
    if (constraint) constraint.active = NO;
    constraint = [width ? self.view.widthAnchor : self.view.heightAnchor constraintEqualToConstant:length];
    constraint.priority = NSLayoutPriorityRequired;
    constraint.active = YES;
    setConfigBool(width ? kKeyLockWidth : kKeyLockHeight, true);
    setConfigInt(width ? kKeyLockedWidth : kKeyLockedHeight, static_cast<int64_t>(length));
    NSScreen *screen = self.view.window.screen ?: NSScreen.mainScreen;
    const CGFloat screenLength = screen ? (width ? screen.frame.size.width : screen.frame.size.height) : 0;
    setConfigInt(width ? kKeyLockedWidthShare : kKeyLockedHeightShare,
                 screenLength > 0 ? std::llround(length / screenLength * 1e6) : 0);
}

- (void)unlockLength:(BOOL)width {
    using namespace waveform_config;
    NSLayoutConstraint *__strong &constraint = width ? _widthConstraint : _heightConstraint;
    if (constraint) constraint.active = NO;
    constraint = nil;
    setConfigBool(width ? kKeyLockWidth : kKeyLockHeight, false);
}

- (void)menuToggleLockWidth:(NSMenuItem *)sender {
    _widthLocked = !_widthLocked;
    if (_widthLocked) [self lockLength:YES];
    else [self unlockLength:YES];
}

- (void)menuToggleLockHeight:(NSMenuItem *)sender {
    _heightLocked = !_heightLocked;
    if (_heightLocked) [self lockLength:NO];
    else [self unlockLength:NO];
}

@end

void SeekbarGridNotify::on_ready(const metadb_handle_ptr &item) {
    WaveformSeekbarController *controller = owner;
    [controller beatgridReady:item];
}
