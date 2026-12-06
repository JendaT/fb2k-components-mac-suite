//
//  PlaybackControlsController.mm
//  foo_jl_playback_controls_ext
//
//  Main controller implementation
//

#import "PlaybackControlsController.h"
#import "PlaybackControlsDisplay.h"
#import "PlaybackControlsView.h"
#import "PlaybackControlsStackedView.h"
#import "../Core/PlaybackControlsConfig.h"
#include "../Core/ShellHostParams.h"
#include "../Core/StepVolume.h"

using playback_controls_host::Layout;

// The classic view already implements the display methods; this says so
// without touching its header.
@interface PlaybackControlsView (PlaybackControlsDisplay) <PlaybackControlsDisplay>
@end

@implementation PlaybackControlsView (PlaybackControlsDisplay)
@end

#include "../../../../shared/PanelBackground.h"
#include "../../../../shared/ThemeColor.h"

NSNotificationName const PlaybackControlsStateDidChangeNotification = @"PlaybackControlsStateDidChangeNotification";

// Weak reference to active controller for callbacks
static __weak PlaybackControlsController *s_activeController = nil;

@interface PlaybackControlsController () <PlaybackControlsViewDelegate>

@property (nonatomic, strong) NSView<PlaybackControlsDisplay> *controlsView;
@property (nonatomic, copy, nullable) NSString *instanceId;

// Writeable versions of readonly properties
@property (nonatomic, assign, readwrite) BOOL isPlaying;
@property (nonatomic, assign, readwrite) BOOL isPaused;
@property (nonatomic, assign, readwrite) float currentVolume;
@property (nonatomic, assign, readwrite) double playbackTime;
@property (nonatomic, assign, readwrite) double trackLength;
@property (nonatomic, copy, readwrite) NSString *topRowText;
@property (nonatomic, copy, readwrite) NSString *bottomRowText;
@property (nonatomic, assign, readwrite) BOOL isEditingMode;

// Compiled titleformat scripts
@property (nonatomic, assign) titleformat_object::ptr topRowScript;
@property (nonatomic, assign) titleformat_object::ptr bottomRowScript;

// Keeps the shared background listener alive
@property (nonatomic, assign) fb2k::objRef backgroundObserver;

@end

@implementation PlaybackControlsController {
    // From the host's parameters at init (jl_host / jl_slot); never saved.
    // Stacked in JL Shell's bar and top band, classic everywhere else.
    Layout _layout;
    // What the volume control showed last: 0 not yet, 1 the slider, 2 steps.
    // Only for the console line when it changes.
    int _volumeModeShown;
}

+ (nullable instancetype)activeController {
    return s_activeController;
}

- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _instanceId = params[@"instance_id"];
        _layout = playback_controls_host::layoutFor(playback_controls_host::fromParameters(params));
        _topRowText = @"Not Playing";
        _bottomRowText = @"";
        _currentVolume = 0.0f;
        _isEditingMode = NO;

        [self compileTitleFormatScripts];
    }
    return self;
}

- (void)dealloc {
    if (s_activeController == self) {
        s_activeController = nil;
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// The classic view, or nil in the stacked layout. Edit mode, the button order
// and the display mode exist only there.
- (nullable PlaybackControlsView *)classicView {
    if (_layout != Layout::Classic) return nil;
    return (PlaybackControlsView *)self.controlsView;
}

- (void)loadView {
    if (_layout == Layout::Stacked) {
        // JL Shell's bar or top band. display_mode and button_order are
        // neither read nor written here.
        console::info("[PlaybackControls] JL Shell: stacked layout");
        PlaybackControlsStackedView *stacked = [[PlaybackControlsStackedView alloc] init];
        stacked.delegate = self;
        self.controlsView = stacked;
        self.view = stacked;
        return;
    }

    // Determine display mode
    playback_controls_config::DisplayMode mode =
        playback_controls_config::getDisplayMode(_instanceId.UTF8String);

    BOOL compact = (mode == playback_controls_config::DisplayModeCompact);

    // Create the main controls view
    self.controlsView = [[PlaybackControlsView alloc] initWithCompactMode:compact];
    self.controlsView.delegate = self;

    [self classicView].trackInfoPosition = static_cast<PlaybackTrackInfoPosition>(
        playback_controls_config::getTrackInfoPosition(_instanceId.UTF8String));
    [self classicView].showsTime = playback_controls_config::isTimeVisible(_instanceId.UTF8String);
    [self classicView].expandsWhenTall = playback_controls_config::isExpandWhenTall(_instanceId.UTF8String);
    [self classicView].laneTimeOnLeft = playback_controls_config::isLaneTimeOnLeft(_instanceId.UTF8String);
    [self classicView].laneTitleOnRight = playback_controls_config::isLaneTitleOnRight(_instanceId.UTF8String);

    // Load button order from config
    [self loadButtonOrder];

    self.view = self.controlsView;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Set as active controller
    s_activeController = self;

    [self applyBackground];
    __weak typeof(self) weakSelf = self;
    self.backgroundObserver = jl_panel_bg::observe([weakSelf] { [weakSelf applyBackground]; });
    [self applyVolumeColor];

    // Initial state update
    [self updatePlaybackState];
    [self updateTrackInfo];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    s_activeController = self;
    [self updatePlaybackState];
    [self updateTrackInfo];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    if (s_activeController == self) {
        s_activeController = nil;
    }
}

#pragma mark - Background

- (void)applyBackground {
    NSColor *color = jl_panel_bg::customColor();
    [self classicView].backgroundFill = color;
    [self classicView].appearance = jl_panel_bg::appearanceForBackground(color);
}

- (void)setBackgroundSystem:(id)sender {
    jl_panel_bg::setSystem();
}

- (void)setBackgroundCustom:(id)sender {
    jl_panel_bg::setCustom(true);
}

- (void)chooseBackgroundColor:(id)sender {
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    panel.showsAlpha = NO;
    panel.color = jl_panel_bg::colorFromARGB(jl_panel_bg::lastCustomColor());
    [panel setTarget:self];
    [panel setAction:@selector(backgroundColorPicked:)];
    panel.continuous = YES;
    [panel makeKeyAndOrderFront:nil];
}

- (void)backgroundColorPicked:(NSColorPanel *)panel {
    jl_panel_bg::setCustomColor(jl_panel_bg::argbFromColor(panel.color));
}

#pragma mark - Volume Color

- (void)applyVolumeColor {
    using namespace playback_controls_config;
    const char *iid = _instanceId.UTF8String;
    NSColor *color = nil;
    switch (getVolumeColorMode(iid)) {
        case VolumeColorGrey: color = NSColor.secondaryLabelColor; break;
        case VolumeColorCustom: color = JLColorFromARGB(getVolumeColor(iid)); break;
        default: break;
    }
    [self classicView].volumeFillColor = color;
}

- (void)setVolumeColorModeFromMenu:(NSMenuItem *)sender {
    playback_controls_config::setVolumeColorMode(
        static_cast<playback_controls_config::VolumeColorMode>(sender.tag), _instanceId.UTF8String);
    [self applyVolumeColor];
}

- (void)chooseVolumeColor:(id)sender {
    NSColorPanel *panel = [NSColorPanel sharedColorPanel];
    panel.showsAlpha = NO;
    panel.color = JLColorFromARGB(playback_controls_config::getVolumeColor(_instanceId.UTF8String));
    [panel setTarget:self];
    [panel setAction:@selector(volumeColorPicked:)];
    panel.continuous = YES;
    [panel makeKeyAndOrderFront:nil];
}

- (void)volumeColorPicked:(NSColorPanel *)panel {
    const char *iid = _instanceId.UTF8String;
    playback_controls_config::setVolumeColor(JLARGBFromColor(panel.color), iid);
    playback_controls_config::setVolumeColorMode(playback_controls_config::VolumeColorCustom, iid);
    [self applyVolumeColor];
}

#pragma mark - Titleformat Compilation

- (void)compileTitleFormatScripts {
    @autoreleasepool {
        try {
            auto compiler = titleformat_compiler::get();

            // Top row format
            std::string topFormat = playback_controls_config::getTopRowFormat(_instanceId.UTF8String);
            compiler->compile_safe(_topRowScript, topFormat.c_str());

            // Bottom row format
            std::string bottomFormat = playback_controls_config::getBottomRowFormat(_instanceId.UTF8String);
            compiler->compile_safe(_bottomRowScript, bottomFormat.c_str());

        } catch (...) {
            console::error("[PlaybackControls] Failed to compile titleformat scripts");
        }
    }
}

#pragma mark - Button Order

- (void)loadButtonOrder {
    PlaybackControlsView *classic = [self classicView];
    if (!classic) return;

    std::string orderJson = playback_controls_config::getButtonOrder(_instanceId.UTF8String);
    NSData *data = [[NSString stringWithUTF8String:orderJson.c_str()]
                    dataUsingEncoding:NSUTF8StringEncoding];

    NSError *error = nil;
    NSArray *order = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];

    if (!error && [order isKindOfClass:[NSArray class]]) {
        [classic setButtonOrder:order];
    }
}

- (void)saveButtonOrder {
    PlaybackControlsView *classic = [self classicView];
    if (!classic) return;

    NSArray *order = [classic buttonOrder];
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:order options:0 error:&error];

    if (!error) {
        NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        playback_controls_config::setButtonOrder(json.UTF8String, _instanceId.UTF8String);
    }
}

#pragma mark - Playback State Updates

- (void)updatePlaybackState {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();

            self.isPlaying = pc->is_playing();
            self.isPaused = pc->is_paused();

            // Update button states in view
            [self.controlsView updatePlayPauseState:self.isPlaying isPaused:self.isPaused];
            [self refreshVolume];

        } catch (...) {
            console::error("[PlaybackControls] Failed to update playback state");
        }
    }
}

- (void)updateTrackInfo {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();

            if (!pc->is_playing()) {
                self.topRowText = @"Not Playing";
                self.bottomRowText = @"";
                self.playbackTime = 0;
                self.trackLength = 0;
            } else {
                // Format top row
                if (_topRowScript.is_valid()) {
                    pfc::string8 result;
                    pc->playback_format_title(NULL, result, _topRowScript, NULL,
                                              playback_control::display_level_all);
                    self.topRowText = [NSString stringWithUTF8String:result.c_str()];
                }

                // Format bottom row
                if (_bottomRowScript.is_valid()) {
                    pfc::string8 result;
                    pc->playback_format_title(NULL, result, _bottomRowScript, NULL,
                                              playback_control::display_level_all);
                    self.bottomRowText = [NSString stringWithUTF8String:result.c_str()];
                }

                // Get timing info
                self.playbackTime = pc->playback_get_position();

                metadb_handle_ptr track;
                if (pc->get_now_playing(track)) {
                    self.trackLength = track->get_length();
                }
            }

            [self.controlsView updateTrackInfoWithTopRow:self.topRowText
                                               bottomRow:self.bottomRowText];

        } catch (...) {
            console::error("[PlaybackControls] Failed to update track info");
        }
    }
}

- (void)refreshVolume {
    @autoreleasepool {
        try {
            auto pc = playback_control_v3::get();
            const bool custom = pc->custom_volume_is_active();
            const int min = custom ? pc->custom_volume_min() : 0;
            const int max = custom ? pc->custom_volume_max() : 0;
            self.currentVolume = pc->get_volume();
            const auto shown = playback_controls_volume::displayFor(
                custom, self.currentVolume, custom ? pc->custom_volume_get() : 0, min, max);

            if (shown.stepped) {
                [self.controlsView updateStepVolume:shown.value
                                        canStepDown:shown.canStepDown
                                          canStepUp:shown.canStepUp];
            } else {
                [self.controlsView updateVolume:shown.db];
            }

            const int mode = shown.stepped ? 2 : 1;
            if (mode != _volumeModeShown) {
                if (shown.stepped) {
                    FB2K_console_formatter() << "[PlaybackControls] Output device volume: steps, "
                                             << shown.value << " (" << min << " to " << max << ")";
                } else if (_volumeModeShown != 0) {
                    console::info("[PlaybackControls] Volume: dB slider");
                }
                _volumeModeShown = mode;
            }
        } catch (...) {
            console::error("[PlaybackControls] Failed to read the volume");
        }
    }
}

#pragma mark - Actions

- (void)playOrPause {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();
            pc->play_or_pause();
        } catch (...) {
            console::error("[PlaybackControls] Failed to play/pause");
        }
    }
}

- (void)stop {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();
            pc->stop();
        } catch (...) {
            console::error("[PlaybackControls] Failed to stop");
        }
    }
}

- (void)previous {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();
            pc->previous();
        } catch (...) {
            console::error("[PlaybackControls] Failed to go to previous");
        }
    }
}

- (void)next {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();
            pc->next();
        } catch (...) {
            console::error("[PlaybackControls] Failed to go to next");
        }
    }
}

- (void)setVolume:(float)volume {
    @autoreleasepool {
        try {
            auto pc = playback_control_v3::get();
            if (pc->custom_volume_is_active()) {
                // A slider left over from before the output changed: never
                // jump the device's volume, show its steps instead.
                [self refreshVolume];
                return;
            }
            pc->set_volume(volume);
        } catch (...) {
            console::error("[PlaybackControls] Failed to set volume");
        }
    }
}

- (void)stepVolume:(int)direction {
    @autoreleasepool {
        try {
            auto pc = playback_control::get();
            if (direction > 0) {
                pc->volume_up();
            } else if (direction < 0) {
                pc->volume_down();
            }
        } catch (...) {
            console::error("[PlaybackControls] Failed to step volume");
        }
    }
    // on_volume_change follows; this shows the new value even if it doesn't.
    [self refreshVolume];
}

- (void)navigateToPlayingTrack {
    @autoreleasepool {
        try {
            auto pm = playlist_manager::get();

            t_size playlistIdx, itemIdx;
            if (pm->get_playing_item_location(&playlistIdx, &itemIdx)) {
                // Activate first, as foobar2000's Show now playing does: playlist
                // views and lists that follow the active playlist switch to it.
                pm->set_active_playlist(playlistIdx);
                pm->playlist_ensure_visible(playlistIdx, itemIdx);
                pm->playlist_set_focus_item(playlistIdx, itemIdx);
            }
        } catch (...) {
            console::error("[PlaybackControls] Failed to navigate to playing track");
        }
    }
}

#pragma mark - Editing Mode

- (void)enterEditingMode {
    PlaybackControlsView *classic = [self classicView];
    if (!classic) return;
    self.isEditingMode = YES;
    [classic enterEditingMode];
}

- (void)exitEditingMode {
    PlaybackControlsView *classic = [self classicView];
    if (!classic) return;
    self.isEditingMode = NO;
    [classic exitEditingMode];
    [self saveButtonOrder];
}

#pragma mark - PlaybackControlsViewDelegate

- (void)controlsViewDidTapPlayPause:(NSView *)view {
    [self playOrPause];
}

- (void)controlsViewDidTapStop:(NSView *)view {
    [self stop];
}

- (void)controlsViewDidTapPrevious:(NSView *)view {
    [self previous];
}

- (void)controlsViewDidTapNext:(NSView *)view {
    [self next];
}

- (void)controlsView:(NSView *)view didChangeVolume:(float)volume {
    [self setVolume:volume];
}

- (void)controlsView:(NSView *)view didStepVolume:(int)direction {
    [self stepVolume:direction];
}

- (void)controlsViewDidTapTrackInfo:(NSView *)view {
    [self navigateToPlayingTrack];
}

- (void)controlsViewDidRequestEditMode:(NSView *)view {
    if (self.isEditingMode) {
        [self exitEditingMode];
    } else {
        [self enterEditingMode];
    }
}

- (void)controlsViewDidChangeButtonOrder:(NSView *)view {
    [self saveButtonOrder];
}

- (void)controlsViewDidRequestContextMenu:(NSView *)view atPoint:(NSPoint)point {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Playback Controls"];

    // Edit layout option
    NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:self.isEditingMode ? @"Done Editing" : @"Edit Layout"
                                                      action:@selector(toggleEditModeFromMenu:)
                                               keyEquivalent:@""];
    editItem.target = self;
    [menu addItem:editItem];

    [menu addItem:[NSMenuItem separatorItem]];

    // Display mode submenu
    NSMenuItem *modeItem = [[NSMenuItem alloc] initWithTitle:@"Display Mode" action:nil keyEquivalent:@""];
    NSMenu *modeSubmenu = [[NSMenu alloc] init];

    NSMenuItem *fullMode = [[NSMenuItem alloc] initWithTitle:@"Full"
                                                      action:@selector(setDisplayModeFull:)
                                               keyEquivalent:@""];
    fullMode.target = self;
    fullMode.state = (playback_controls_config::getDisplayMode(_instanceId.UTF8String) == playback_controls_config::DisplayModeFull)
                     ? NSControlStateValueOn : NSControlStateValueOff;
    [modeSubmenu addItem:fullMode];

    NSMenuItem *compactMode = [[NSMenuItem alloc] initWithTitle:@"Compact"
                                                         action:@selector(setDisplayModeCompact:)
                                                  keyEquivalent:@""];
    compactMode.target = self;
    compactMode.state = (playback_controls_config::getDisplayMode(_instanceId.UTF8String) == playback_controls_config::DisplayModeCompact)
                        ? NSControlStateValueOn : NSControlStateValueOff;
    [modeSubmenu addItem:compactMode];

    modeItem.submenu = modeSubmenu;
    [menu addItem:modeItem];

    // Track info position submenu
    NSMenuItem *infoItem = [[NSMenuItem alloc] initWithTitle:@"Track Info" action:nil keyEquivalent:@""];
    NSMenu *infoSubmenu = [[NSMenu alloc] init];
    // Three lanes always put the title on top, so only Hidden applies there
    infoSubmenu.autoenablesItems = NO;
    const BOOL threeLanes = [self classicView].isExpanded;
    struct { NSString *title; PlaybackTrackInfoPosition pos; } infoOptions[] = {
        {@"Right of Buttons", PlaybackTrackInfoPositionInline},
        {@"Above Buttons", PlaybackTrackInfoPositionTop},
        {@"Below Buttons", PlaybackTrackInfoPositionBottom},
        {@"Hidden", PlaybackTrackInfoPositionHidden},
    };
    for (const auto &opt : infoOptions) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:opt.title
                                                      action:@selector(setTrackInfoPositionFromMenu:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = opt.pos;
        item.state = ([self classicView].trackInfoPosition == opt.pos) ? NSControlStateValueOn
                                                                       : NSControlStateValueOff;
        if (threeLanes && opt.pos != PlaybackTrackInfoPositionHidden) {
            item.enabled = NO;
            item.toolTip = @"The three-lane layout keeps the title on top. Untick Three Lanes When Tall, or make the panel shorter.";
        }
        [infoSubmenu addItem:item];
    }
    [infoSubmenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *timeItem = [[NSMenuItem alloc] initWithTitle:@"Show Time"
                                                      action:@selector(toggleShowTime:)
                                               keyEquivalent:@""];
    timeItem.target = self;
    timeItem.state = [self classicView].showsTime ? NSControlStateValueOn : NSControlStateValueOff;
    [infoSubmenu addItem:timeItem];
    NSMenuItem *expandItem = [[NSMenuItem alloc] initWithTitle:@"Three Lanes When Tall"
                                                        action:@selector(toggleExpandWhenTall:)
                                                 keyEquivalent:@""];
    expandItem.target = self;
    expandItem.state = [self classicView].expandsWhenTall ? NSControlStateValueOn : NSControlStateValueOff;
    expandItem.toolTip = @"Title, then buttons and time, then volume, when the panel has room";
    [infoSubmenu addItem:expandItem];

    // Which end of the button lane the time sits at, in three lanes
    NSMenuItem *sideItem = [[NSMenuItem alloc] initWithTitle:@"Three-Lane Time" action:nil keyEquivalent:@""];
    NSMenu *sideSubmenu = [[NSMenu alloc] init];
    struct { NSString *title; BOOL left; } sideOptions[] = {
        {@"Left of Buttons", YES},
        {@"Right of Buttons", NO},
    };
    for (const auto &opt : sideOptions) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:opt.title
                                                      action:@selector(setLaneTimeSideFromMenu:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = opt.left ? 1 : 0;
        item.state = ([self classicView].laneTimeOnLeft == opt.left) ? NSControlStateValueOn
                                                                     : NSControlStateValueOff;
        [sideSubmenu addItem:item];
    }
    sideItem.submenu = sideSubmenu;
    [infoSubmenu addItem:sideItem];

    // Which side the artist/title lines up with, in three lanes
    NSMenuItem *titleSideItem = [[NSMenuItem alloc] initWithTitle:@"Three-Lane Title" action:nil keyEquivalent:@""];
    NSMenu *titleSideSubmenu = [[NSMenu alloc] init];
    struct { NSString *title; BOOL right; } titleOptions[] = {
        {@"Left", NO},
        {@"Right", YES},
    };
    for (const auto &opt : titleOptions) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:opt.title
                                                      action:@selector(setLaneTitleSideFromMenu:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = opt.right ? 1 : 0;
        item.state = ([self classicView].laneTitleOnRight == opt.right) ? NSControlStateValueOn
                                                                        : NSControlStateValueOff;
        [titleSideSubmenu addItem:item];
    }
    titleSideItem.submenu = titleSideSubmenu;
    [infoSubmenu addItem:titleSideItem];

    infoItem.submenu = infoSubmenu;
    [menu addItem:infoItem];

    // Background submenu (shared with Playlist Organizer and SimPlaylist)
    BOOL custom = jl_panel_bg::isCustom();
    NSMenuItem *bgItem = [[NSMenuItem alloc] initWithTitle:@"Background" action:nil keyEquivalent:@""];
    NSMenu *bgSubmenu = [[NSMenu alloc] init];
    NSMenuItem *bgSystem = [[NSMenuItem alloc] initWithTitle:@"System"
                                                      action:@selector(setBackgroundSystem:)
                                               keyEquivalent:@""];
    bgSystem.target = self;
    bgSystem.state = custom ? NSControlStateValueOff : NSControlStateValueOn;
    [bgSubmenu addItem:bgSystem];
    NSMenuItem *bgCustom = [[NSMenuItem alloc] initWithTitle:@"Custom Color"
                                                      action:@selector(setBackgroundCustom:)
                                               keyEquivalent:@""];
    bgCustom.target = self;
    bgCustom.state = custom ? NSControlStateValueOn : NSControlStateValueOff;
    [bgSubmenu addItem:bgCustom];
    NSMenuItem *bgChoose = [[NSMenuItem alloc] initWithTitle:@"Choose Color…"
                                                      action:@selector(chooseBackgroundColor:)
                                               keyEquivalent:@""];
    bgChoose.target = self;
    [bgSubmenu addItem:bgChoose];
    [bgSubmenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *bgNote = [[NSMenuItem alloc] initWithTitle:@"Shared with Playlist Organizer and SimPlaylist"
                                                    action:nil
                                             keyEquivalent:@""];
    bgNote.enabled = NO;
    [bgSubmenu addItem:bgNote];
    bgItem.submenu = bgSubmenu;
    [menu addItem:bgItem];

    // Volume slider fill
    const auto volumeMode = playback_controls_config::getVolumeColorMode(_instanceId.UTF8String);
    NSMenuItem *volColorItem = [[NSMenuItem alloc] initWithTitle:@"Volume Color" action:nil keyEquivalent:@""];
    NSMenu *volColorSubmenu = [[NSMenu alloc] init];
    struct { NSString *title; playback_controls_config::VolumeColorMode mode; } volOptions[] = {
        {@"System Accent", playback_controls_config::VolumeColorAccent},
        {@"Grey", playback_controls_config::VolumeColorGrey},
        {@"Custom Color", playback_controls_config::VolumeColorCustom},
    };
    for (const auto &opt : volOptions) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:opt.title
                                                      action:@selector(setVolumeColorModeFromMenu:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = opt.mode;
        item.state = (volumeMode == opt.mode) ? NSControlStateValueOn : NSControlStateValueOff;
        [volColorSubmenu addItem:item];
    }
    NSMenuItem *volChoose = [[NSMenuItem alloc] initWithTitle:@"Choose Color…"
                                                       action:@selector(chooseVolumeColor:)
                                                keyEquivalent:@""];
    volChoose.target = self;
    [volColorSubmenu addItem:volChoose];
    volColorItem.submenu = volColorSubmenu;
    [menu addItem:volColorItem];

    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)toggleEditModeFromMenu:(id)sender {
    if (self.isEditingMode) {
        [self exitEditingMode];
    } else {
        [self enterEditingMode];
    }
}

- (void)setTrackInfoPositionFromMenu:(NSMenuItem *)sender {
    auto pos = static_cast<PlaybackTrackInfoPosition>(sender.tag);
    [self classicView].trackInfoPosition = pos;
    playback_controls_config::setTrackInfoPosition(
        static_cast<playback_controls_config::TrackInfoPosition>(pos), _instanceId.UTF8String);
}

- (void)toggleShowTime:(id)sender {
    BOOL show = ![self classicView].showsTime;
    [self classicView].showsTime = show;
    playback_controls_config::setTimeVisible(show, _instanceId.UTF8String);
}

- (void)setLaneTitleSideFromMenu:(NSMenuItem *)sender {
    BOOL right = (sender.tag == 1);
    [self classicView].laneTitleOnRight = right;
    playback_controls_config::setLaneTitleOnRight(right, _instanceId.UTF8String);
}

- (void)setLaneTimeSideFromMenu:(NSMenuItem *)sender {
    BOOL left = (sender.tag == 1);
    [self classicView].laneTimeOnLeft = left;
    playback_controls_config::setLaneTimeOnLeft(left, _instanceId.UTF8String);
}

- (void)toggleExpandWhenTall:(id)sender {
    BOOL expand = ![self classicView].expandsWhenTall;
    [self classicView].expandsWhenTall = expand;
    playback_controls_config::setExpandWhenTall(expand, _instanceId.UTF8String);
}

- (void)setDisplayModeFull:(id)sender {
    playback_controls_config::setDisplayMode(playback_controls_config::DisplayModeFull,
                                             _instanceId.UTF8String);
    [[self classicView] setCompactMode:NO];
}

- (void)setDisplayModeCompact:(id)sender {
    playback_controls_config::setDisplayMode(playback_controls_config::DisplayModeCompact,
                                             _instanceId.UTF8String);
    [[self classicView] setCompactMode:YES];
}

@end
