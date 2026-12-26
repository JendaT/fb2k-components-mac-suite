//
//  SimPlaylistContextMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistContextMenu.h.
//

#import "SimPlaylistContextMenu.h"
#import "SimPlaylistTrackMenu.h"
#import "SimPlaylistController+Binding.h"
#import "../Core/PlaylistCommands.h"
#import "../Integration/DecorationCoordinator.h"
#include "../Integration/HostServices.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SourceHost.h"
#import "SimPlaylistHostCommands.h"
#include "simplaylist/fb2k/PanelTrackMenu.h"
#include "../../../../shared/mac/Bridge.h"

#include <memory>

namespace {

// Modal: its answer comes before this returns.
void askForText(const simplaylist::TextPrompt &prompt, const std::function<void(std::optional<std::string>)> &onMain) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = jl::ns(prompt.title);
    alert.informativeText = jl::ns(prompt.message);
    [alert addButtonWithTitle:jl::ns(prompt.ok)];
    [alert addButtonWithTitle:jl::ns(prompt.cancel)];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
    field.stringValue = jl::ns(prompt.text);
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    const bool taken = [alert runModal] == NSAlertFirstButtonReturn;
    onMain(taken ? std::optional<std::string>(jl::str(field.stringValue)) : std::nullopt);
}

struct MenuPort final : simplaylist::TrackMenuPort {
    explicit MenuPort(id<SimPlaylistContextMenuHost> h) : host(h) {}

    bool linksLive() override { return [host contextMenuLinksLive]; }
    std::optional<simplaylist::search::TrackSource> sourceOf(const std::string &location, uint32_t subsong,
                                                             const std::vector<SourceRelations::Relation> &asked) override {
        return simplaylist::search::sourceOfTrack(location, subsong, asked);
    }
    void navigate(BrowserLinks::Navigation go) override { [host contextMenuNavigate:go]; }
    bool browserVisible() override { return SimPlaylistVisibleBrowserPanelExists(); }
    std::optional<std::vector<jl::MenuItem>> styles() override {
        styleItem = [host contextMenuDisplayStyleItem];
        return styleItem ? std::optional<std::vector<jl::MenuItem>>(std::in_place) : std::nullopt;  // the item brings its own
    }
    simplaylist::RowDecorators *decorators() override { return host.contextMenuDecorationCoordinator.decorators; }
    void askText(simplaylist::TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) override {
        askForText(prompt, onMain);
    }
    void showSelectionInBrowser() override { [host contextMenuShowSelectionInBrowser]; }
    void removeSelection() override { [host contextMenuRemoveSelection]; }

    __weak id<SimPlaylistContextMenuHost> host;
    NSMenuItem *styleItem = nil;
};

}  // namespace

@interface SimPlaylistContextMenu () <SimPlaylistTrackMenuTarget> {
    std::unique_ptr<MenuPort> _port;
    std::unique_ptr<simplaylist::PanelTrackMenu> _menu;  // after the port it asks; none once the panel has gone
    SimPlaylistHostCommands *_hostCommands;
}
@end

@implementation SimPlaylistContextMenu

- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host
                    commands:(PlaylistCommands *)commands
                     session:(simplaylist::PlaylistViewportSession *)session {
    self = [super init];
    if (self) {
        _port = std::make_unique<MenuPort>(host);
        _hostCommands = [[SimPlaylistHostCommands alloc] init];
        _menu = std::make_unique<simplaylist::PanelTrackMenu>(
            simplaylist::PanelTrackMenu::Host{*_port, *session, commands.core, simplaylist::hostExecutor()});
    }
    return self;
}

- (void)detach {
    _menu.reset();
}

- (void)showForHandles:(metadb_handle_list_cref)handles
          clickedTrack:(const metadb_handle_ptr &)clickedTrack
               atPoint:(NSPoint)point
                inView:(NSView *)view {
    const metadb_handle_ptr clicked = clickedTrack;
    simplaylist::runGuarded("Context menu build", ^{
        NSMenu *menu = [self menuForHandles:handles clickedTrack:clicked];
        if (!menu) return;

        // Show menu
        NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
        [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
        [_hostCommands menuClosed];
    });
}

- (nullable NSMenu *)menuForHandles:(metadb_handle_list_cref)handles clickedTrack:(const metadb_handle_ptr &)clickedTrack {
    if (!_menu) return nil;
    NSArray<NSMenuItem *> *hostItems = [_hostCommands itemsForTracks:handles];
    if (!hostItems) return nil;

    std::vector<jl::MenuItem> items = _menu->open(handles, clickedTrack);
    _menu->hostCommandsMade(items);

    NSMenu *menu = [SimPlaylistTrackMenu menuWithItems:items target:self hostItems:hostItems styleItem:_port->styleItem];
    _port->styleItem = nil;
    return menu;
}

- (void)trackMenuItemClicked:(NSMenuItem *)sender {
    if (_menu) _menu->choose([SimPlaylistTrackMenu idOf:sender]);
}

@end
