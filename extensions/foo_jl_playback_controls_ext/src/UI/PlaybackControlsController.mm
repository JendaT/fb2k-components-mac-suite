//
//  PlaybackControlsController.mm
//  foo_jl_playback_controls_ext
//
//  Main controller implementation
//

#include <foobar2000/SDK/foobar2000.h>
#import "PlaybackControlsController.h"
#import "PlaybackControlsCustomizePanel.h"
#import "PlaybackControlsPanelView.h"
#include "../Integration/PreferencesPage.h"
#include "Bridge.h"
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
        const controls::PanelShared shared{controls::arrangements(), controls::services().log, controls::playerUpdates(),
                                           controls::volumeMemory(), controls::selectors(), controls::menuCommands(),
                                           controls::services().settings};
        _model = std::make_unique<controls::PanelModel>(jl::hostParameters(params), shared, std::make_unique<controls::SdkPlayer>(), _display);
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
        case controls::MenuCustomize:
            if (_display.view) [PlaybackControlsCustomizePanel customize:_display.view model:*_model];
            break;
        case controls::MenuSaveAsNew: [self saveAsNew]; break;
        case controls::MenuSeparate: [self offerSeparateLine]; break;
        case controls::MenuSettings: ui_control::get()->show_preferences(kPlaybackControlsPreferencesPage); break;
    }
}

- (void)saveAsNew {
    NSWindow *window = self.view.window;
    if (!window) return;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Save the arrangement as";
    alert.informativeText = @"This panel uses the new one from then on.";
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
    field.stringValue = jl::ns(_model->nameForNew());
    field.accessibilityLabel = @"Name";
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    __weak PlaybackControlsController *weakSelf = self;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        PlaybackControlsController *controller = weakSelf;
        if (!controller || response != NSAlertFirstButtonReturn) return;
        if (const jl::Status saved = controller->_model->saveAsNew(jl::str(field.stringValue)); !saved) {
            controls::services().prompts->ask({.title = "The arrangement wasn't saved", .message = saved.error().message, .warning = true}, {});
        }
    }];
}

- (void)offerSeparateLine {
    const std::string line = _model->separateLine();
    controls::services().prompts->ask(controls::separatePrompt(line), [line](int button) {
        if (button != controls::kCopyLine) return;
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:jl::ns(line) forType:NSPasteboardTypeString];
    });
}

@end
