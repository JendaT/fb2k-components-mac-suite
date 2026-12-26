//
//  PlaybackControlsController.mm
//  foo_jl_playback_controls_ext
//
//  Main controller implementation
//

#include <foobar2000/SDK/foobar2000.h>
#import "PlaybackControlsController.h"
#import "PlaybackControlsCustomizePanel.h"
#import "PlaybackControlsDialogs.h"
#import "PlaybackControlsPanelView.h"
#include "../Integration/PreferencesPage.h"
#include "Bridge.h"
#include "playback_controls/ControlsPreferences.h"
#include "playback_controls/fb2k/ControlsHost.h"
#include "playback_controls/fb2k/SdkPlayer.h"

namespace controls = jl::playback_controls;

@implementation PlaybackControlsController {
    PlaybackControlsPanelDisplay _display;
    std::unique_ptr<controls::PanelModel> _model;  // after _display, which it uses
}

- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _model = std::make_unique<controls::PanelModel>(jl::hostParameters(params), controls::panelShared(), std::make_unique<controls::SdkPlayer>(), _display);
    }
    return self;
}

- (void)dealloc {
    [_display.view clearModel];  // the host may keep the view longer
}

- (void)loadView {
    PlaybackControlsPanelView *view = [[PlaybackControlsPanelView alloc] initWithModel:*_model memory:controls::volumeMemory()];
    __weak PlaybackControlsController *weakSelf = self;
    view.onMenuCommand = ^(int command) { [weakSelf chooseMenuCommand:command]; };
    _display.view = view;
    self.view = view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _model->refresh();
}

- (void)viewWillAppear {
    [super viewWillAppear];
    _model->shown();
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    [_display.view endEditing];
    _model->hidden();
}

#pragma mark - Context menu

- (void)chooseMenuCommand:(int)command {
    switch (command) {
        case controls::MenuCustomize: [self playbackControlsCustomize:nil]; break;
        case controls::MenuSaveAsNew: [self saveAsNew]; break;
        case controls::MenuSeparate: PlaybackControlsOfferLine(*controls::services().prompts, _model->separateLine()); break;
        case controls::MenuSettings: ui_control::get()->show_preferences(kPlaybackControlsPreferencesPage); break;
    }
}

- (void)playbackControlsCustomize:(id)sender {
    if (_display.view) [PlaybackControlsCustomizePanel customize:_display.view model:*_model];
}

- (void)saveAsNew {
    __weak PlaybackControlsController *weakSelf = self;
    PlaybackControlsAskName(self.view.window, @"Save the arrangement as", @"This panel uses the new one from then on.", @"Save",
                            jl::ns(_model->nameForNew()), ^(NSString *name) {
        PlaybackControlsController *controller = weakSelf;
        if (!controller) return;
        if (const jl::Status saved = controller->_model->saveAsNew(jl::str(name)); !saved) {
            controls::services().prompts->ask(controls::failedPrompt("The arrangement wasn't saved", saved.error()), {});
        }
    });
}

@end
