//
//  PlaylistTabsController.mm
//  foo_jl_playlist_tabs
//

#include "../fb2k_sdk.h"
#import "PlaylistTabsController.h"
#import "PlaylistTabsView.h"
#include "Bridge.h"
#include "Services.h"
#include "playlist_tabs/fb2k/SdkPlaylists.h"

using namespace jl::playlist_tabs;

namespace {

class PanelDisplay final : public TabsDisplay {
public:
    __weak PlaylistTabsView *view = nil;

    void show(const TabList &list) override { [view showList:list]; }

    void askName(const std::string &current, std::function<void(std::string)> named) override {
        NSWindow *window = view.window;
        if (!window) return;
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Rename Playlist";
        [alert addButtonWithTitle:@"Rename"];
        [alert addButtonWithTitle:@"Cancel"];
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
        field.stringValue = jl::ns(current);
        field.accessibilityLabel = @"Name";
        alert.accessoryView = field;
        alert.window.initialFirstResponder = field;
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) named(jl::str(field.stringValue));
        }];
    }
};

}  // namespace

@implementation PlaylistTabsController {
    PanelDisplay _display;
    std::unique_ptr<TabsModel> _model;  // after _display, which it uses
    jl::ObserverList<>::Token _changes;
}

- (void)loadView {
    PlaylistTabsView *view = [[PlaylistTabsView alloc] initWithFrame:NSMakeRect(0, 0, 400, 26)];
    _display.view = view;
    self.view = view;

    __weak PlaylistTabsView *weakView = view;
    jl::PromptOptions prompts;
    prompts.place = jl::PromptOptions::Place::Sheet;
    prompts.window = [weakView] { return (__bridge void *)weakView.window; };
    _model = std::make_unique<TabsModel>(makeSdkPlaylists(), jl::makeExecutor(), jl::makePrompts(prompts), _display);

    __weak PlaylistTabsController *weakSelf = self;
    view.onClick = ^(const std::string &playlist, int clicks) {
        if (PlaylistTabsController *controller = weakSelf) controller->_model->click(playlist, clicks);
    };
    view.onNew = ^{
        if (PlaylistTabsController *controller = weakSelf) controller->_model->choose(MenuNew, {});
    };
    view.menuFor = ^NSMenu *(const std::string &playlist) {
        PlaylistTabsController *controller = weakSelf;
        if (!controller) return nil;
        return jl::menu(controller->_model->menu(playlist), [weakSelf, playlist](int command) {
            if (PlaylistTabsController *chosen = weakSelf) chosen->_model->choose(command, playlist);
        });
    };
    _changes = playlistChanges().add([weakSelf] {
        if (PlaylistTabsController *controller = weakSelf) controller->_model->playlistsChanged();
    });
    _model->refresh();
}

@end
