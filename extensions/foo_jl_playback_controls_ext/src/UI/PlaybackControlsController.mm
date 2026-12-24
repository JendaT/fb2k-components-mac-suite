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
#include "playback_controls/ControlsMenu.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/StepVolume.h"

using jl::MenuItem;
using jl::playback_controls::DisplayMode;
using playback_controls_host::Layout;

// The classic view already implements the display methods; this says so
// without touching its header.
@interface PlaybackControlsView (PlaybackControlsDisplay) <PlaybackControlsDisplay>
@end

@implementation PlaybackControlsView (PlaybackControlsDisplay)
@end

NSNotificationName const PlaybackControlsStateDidChangeNotification = @"PlaybackControlsStateDidChangeNotification";

// Weak reference to active controller for callbacks
static __weak PlaybackControlsController *s_activeController = nil;

@interface PlaybackControlsController () <PlaybackControlsViewDelegate>

@property (nonatomic, strong) NSView<PlaybackControlsDisplay> *controlsView;
@property (nonatomic, copy, nullable) NSString *instanceId;

// Writeable versions of readonly properties
@property (nonatomic, assign, readwrite) BOOL isEditingMode;

// Compiled titleformat scripts
@property (nonatomic, assign) titleformat_object::ptr topRowScript;
@property (nonatomic, assign) titleformat_object::ptr bottomRowScript;

@end

@implementation PlaybackControlsController {
    // From the host's parameters at init (jl_host / jl_slot); never saved.
    // Stacked in JL Shell's bar and top band, classic everywhere else.
    Layout _layout;
    jl::playback_controls::ControlsState _state;
    jl::playback_controls::VolumeModeLog _volumeModeLog;
}

+ (nullable instancetype)activeController {
    return s_activeController;
}

- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _instanceId = params[@"instance_id"];
        _layout = playback_controls_host::layoutFor(playback_controls_host::fromParameters(params));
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

    // Load button order from config
    [self loadButtonOrder];

    self.view = self.controlsView;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Set as active controller
    s_activeController = self;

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

#pragma mark - State

- (BOOL)isPlaying { return _state.playing; }
- (BOOL)isPaused { return _state.paused; }
- (float)currentVolume { return _state.volume; }
- (double)playbackTime { return _state.time; }
- (double)trackLength { return _state.length; }
// nil if the text isn't valid UTF-8, which the views show as empty
- (NSString *)topRowText { return [NSString stringWithUTF8String:_state.topRow.c_str()]; }
- (NSString *)bottomRowText { return [NSString stringWithUTF8String:_state.bottomRow.c_str()]; }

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

            _state.playing = pc->is_playing();
            _state.paused = pc->is_paused();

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
                _state.clearTrack();
            } else {
                // Format top row
                if (_topRowScript.is_valid()) {
                    pfc::string8 result;
                    pc->playback_format_title(NULL, result, _topRowScript, NULL,
                                              playback_control::display_level_all);
                    _state.topRow = result.c_str();
                }

                // Format bottom row
                if (_bottomRowScript.is_valid()) {
                    pfc::string8 result;
                    pc->playback_format_title(NULL, result, _bottomRowScript, NULL,
                                              playback_control::display_level_all);
                    _state.bottomRow = result.c_str();
                }

                // Get timing info
                _state.time = pc->playback_get_position();

                metadb_handle_ptr track;
                if (pc->get_now_playing(track)) {
                    _state.length = track->get_length();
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
            _state.volume = pc->get_volume();
            const auto shown = jl::playback_controls::displayFor(
                custom, _state.volume, custom ? pc->custom_volume_get() : 0, min, max);

            if (shown.stepped) {
                [self.controlsView updateStepVolume:shown.value
                                        canStepDown:shown.canStepDown
                                          canStepUp:shown.canStepUp];
            } else {
                [self.controlsView updateVolume:shown.db];
            }

            if (const auto line = _volumeModeLog.line(shown, min, max)) {
                console::info(("[PlaybackControls] " + *line).c_str());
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
    const auto mode = static_cast<DisplayMode>(playback_controls_config::getDisplayMode(_instanceId.UTF8String));
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Playback Controls"];
    [self addItems:jl::playback_controls::controlsMenu(self.isEditingMode, mode) to:menu];
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

- (void)addItems:(const std::vector<MenuItem> &)items to:(NSMenu *)menu {
    for (const MenuItem &item : items) {
        if (item.kind == MenuItem::Kind::Separator) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        const BOOL command = item.kind == MenuItem::Kind::Command;
        NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:@(item.title.c_str())
                                                          action:command ? @selector(menuItemChosen:) : nil
                                                   keyEquivalent:@""];
        if (command) {
            menuItem.target = self;
            menuItem.tag = item.id;
            menuItem.state = item.checked ? NSControlStateValueOn : NSControlStateValueOff;
        } else {
            menuItem.submenu = [[NSMenu alloc] init];
            [self addItems:item.children to:menuItem.submenu];
        }
        [menu addItem:menuItem];
    }
}

- (void)menuItemChosen:(NSMenuItem *)sender {
    switch (sender.tag) {
        case jl::playback_controls::MenuToggleEditing:
            [self controlsViewDidRequestEditMode:self.controlsView];
            break;
        // The view would have to be reloaded to apply these
        case jl::playback_controls::MenuFull:
            playback_controls_config::setDisplayMode(playback_controls_config::DisplayModeFull,
                                                     _instanceId.UTF8String);
            break;
        case jl::playback_controls::MenuCompact:
            playback_controls_config::setDisplayMode(playback_controls_config::DisplayModeCompact,
                                                     _instanceId.UTF8String);
            break;
    }
}

@end
