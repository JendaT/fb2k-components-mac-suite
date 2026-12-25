//
//  PlaybackControlsController.mm
//  foo_jl_playback_controls_ext
//
//  Main controller implementation
//

#include <foobar2000/SDK/foobar2000.h>
#import "PlaybackControlsController.h"
#import "PlaybackControlsDisplay.h"
#import "PlaybackControlsView.h"
#import "PlaybackControlsStackedView.h"
#include "Bridge.h"
#include "playback_controls/ControlsPanel.h"
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkPlayer.h"

namespace controls = jl::playback_controls;

// The classic view already implements the display methods; this says so
// without touching its header.
@interface PlaybackControlsView (PlaybackControlsDisplay) <PlaybackControlsDisplay>
@end

@implementation PlaybackControlsView (PlaybackControlsDisplay)
@end

NSNotificationName const PlaybackControlsStateDidChangeNotification = @"PlaybackControlsStateDidChangeNotification";

namespace {

struct ViewDisplay final : controls::ControlsDisplay {
    __weak NSView<PlaybackControlsDisplay> *view;
    __weak PlaybackControlsView *classic;

    void showPlayback(const controls::ControlsState &state) override {
        [view updatePlayPauseState:!state.dimsTrack() isPaused:!state.showsPause()];
    }
    void showTrack(const controls::ControlsState &state) override {
        [view updateTrackInfoWithTopRow:jl::ns(state.topRow) bottomRow:jl::ns(state.bottomRow)];
    }
    void showVolume(const controls::VolumeDisplay &volume) override {
        if (volume.stepped) {
            [view updateStepVolume:volume.value canStepDown:volume.canStepDown canStepUp:volume.canStepUp
                 deviceMuted:volume.deviceMuted ? @(*volume.deviceMuted) : nil];
        } else {
            [view updateVolume:volume.db];
        }
    }
    void showEditing(bool editing) override {
        if (editing) {
            [classic enterEditingMode];
        } else {
            [classic exitEditingMode];
        }
    }
};

}  // namespace

@interface PlaybackControlsController () <PlaybackControlsViewDelegate>
@end

@implementation PlaybackControlsController {
    ViewDisplay _display;
    std::unique_ptr<controls::ControlsPanel> _panel;  // after _display, which it uses
}

- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _panel = std::make_unique<controls::ControlsPanel>(jl::hostParameters(params), controls::services().settings,
                                                           controls::services().log, std::make_unique<controls::SdkPlayer>(),
                                                           controls::playerUpdates(), controls::volumeMemory(), _display);
    }
    return self;
}

- (void)loadView {
    _panel->open();
    NSView<PlaybackControlsDisplay> *view = nil;
    if (_panel->layout() == controls::Layout::Stacked) {
        view = [[PlaybackControlsStackedView alloc] initWithMemory:controls::volumeMemory()];
    } else {
        PlaybackControlsView *classic = [[PlaybackControlsView alloc] initWithOrder:_panel->order() memory:controls::volumeMemory()];
        _display.classic = classic;
        view = classic;
    }
    view.delegate = self;
    _display.view = view;
    self.view = view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _panel->refresh();
}

- (void)viewWillAppear {
    [super viewWillAppear];
    _panel->shown();
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    _panel->hidden();
}

#pragma mark - PlaybackControlsViewDelegate

- (void)controlsViewDidTapPlayPause:(NSView *)view {
    _panel->player().playOrPause();
}

- (void)controlsViewDidTapStop:(NSView *)view {
    _panel->player().stop();
}

- (void)controlsViewDidTapPrevious:(NSView *)view {
    _panel->player().previous();
}

- (void)controlsViewDidTapNext:(NSView *)view {
    _panel->player().next();
}

- (void)controlsView:(NSView *)view didChangeVolume:(float)volume {
    _panel->setVolume(volume);
}

- (void)controlsView:(NSView *)view didStepVolume:(int)direction {
    _panel->stepVolume(direction);
}

- (void)controlsViewDidToggleDeviceMute:(NSView *)view {
    _panel->toggleDeviceMute();
}

- (void)controlsViewDidTapTrackInfo:(NSView *)view {
    _panel->player().showPlayingTrack();
}

- (void)controlsViewDidRequestEditMode:(NSView *)view {
    _panel->toggleEditing();
}

- (void)controlsViewDidChangeButtonOrder:(NSView *)view {
    _panel->saveOrder();
}

- (void)controlsViewDidRequestContextMenu:(NSView *)view atPoint:(NSPoint)point {
    __weak PlaybackControlsController *weakSelf = self;
    NSMenu *menu = jl::menu(_panel->menu(), [weakSelf](int command) {
        PlaybackControlsController *controller = weakSelf;
        if (controller) controller->_panel->choose(command);
    });
    menu.title = @"Playback Controls";
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}

@end
