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
#include "simplaylist/fb2k/PanelTrackMenu.h"
#include "../../../../shared/mac/Bridge.h"

#include <SDK/menu_helpers.h>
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
    // Context menu manager - must be stored for execute_by_id to work
    contextmenu_manager_v2::ptr _contextMenuManager;
    contextmenu_manager::ptr _contextMenuManagerV1;
    // The v2 manager's tree, kept while its menu is up: the SDK doesn't say whether a pick needs it
    menu_tree_item::ptr _contextMenuRoot;
}
@end

@implementation SimPlaylistContextMenu

- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host
                    commands:(PlaylistCommands *)commands
                     session:(simplaylist::PlaylistViewportSession *)session {
    self = [super init];
    if (self) {
        _port = std::make_unique<MenuPort>(host);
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
        _contextMenuRoot.release();
    });
}

- (nullable NSMenu *)menuForHandles:(metadb_handle_list_cref)handles clickedTrack:(const metadb_handle_ptr &)clickedTrack {
    // Clear previous managers
    _contextMenuRoot.release();
    _contextMenuManager.release();
    _contextMenuManagerV1.release();
    if (!_menu) return nil;

    _contextMenuManager = contextmenu_manager_v2::tryGet();
    contextmenu_node *rootV1 = nullptr;
    if (_contextMenuManager.is_valid()) {
        _contextMenuManager->init_context(handles, 0);
        _contextMenuRoot = _contextMenuManager->build_menu();
        if (!_contextMenuRoot.is_valid()) return nil;
    } else {
        // Fall back to v1
        _contextMenuManagerV1 = contextmenu_manager::g_create();
        _contextMenuManagerV1->init_context(handles, 0);
        rootV1 = _contextMenuManagerV1->get_root();
        if (!rootV1) return nil;
    }

    std::vector<jl::MenuItem> items = _menu->open(handles, clickedTrack);
    NSMenu *made = [[NSMenu alloc] initWithTitle:@""];
    made.autoenablesItems = NO;
    if (rootV1) [self buildNSMenuFromNode:made parentNode:rootV1 contextManager:_contextMenuManagerV1 baseID:0];
    else [self buildNSMenu:made fromMenuItem:_contextMenuRoot contextManager:_contextMenuManager];
    NSArray<NSMenuItem *> *hostItems = [made.itemArray copy];
    [made removeAllItems];
    _menu->hostCommandsMade(items);

    NSMenu *menu = [SimPlaylistTrackMenu menuWithItems:items target:self hostItems:hostItems styleItem:_port->styleItem];
    _port->styleItem = nil;
    return menu;
}

- (void)trackMenuItemClicked:(NSMenuItem *)sender {
    if (_menu) _menu->choose([SimPlaylistTrackMenu idOf:sender]);
}

- (void)buildNSMenu:(NSMenu *)menu fromMenuItem:(menu_tree_item::ptr)item contextManager:(contextmenu_manager_v2::ptr)cmm {
    for (size_t i = 0; i < item->childCount(); i++) {
        menu_tree_item::ptr child = item->childAt(i);

        switch (child->type()) {
            case menu_tree_item::itemSeparator: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case menu_tree_item::itemCommand: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClicked:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->commandID();

                menu_flags_t flags = child->flags();
                menuItem.enabled = !(flags & menu_flags::disabled);
                menuItem.state = (flags & menu_flags::checked) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case menu_tree_item::itemSubmenu: {
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenu:submenu fromMenuItem:child contextManager:cmm];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }
        }
    }
}

- (void)buildNSMenuFromNode:(NSMenu *)menu parentNode:(contextmenu_node *)parent contextManager:(contextmenu_manager::ptr)cmm baseID:(int)baseID {
    for (t_size i = 0; i < parent->get_num_children(); i++) {
        contextmenu_node *child = parent->get_child(i);

        switch (child->get_type()) {
            case contextmenu_item_node::TYPE_SEPARATOR: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case contextmenu_item_node::TYPE_COMMAND: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClickedV1:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->get_id();

                unsigned flags = child->get_display_flags();
                menuItem.enabled = !(flags & contextmenu_item_node::FLAG_DISABLED);
                menuItem.state = (flags & contextmenu_item_node::FLAG_CHECKED) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case contextmenu_item_node::TYPE_POPUP: {
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenuFromNode:submenu parentNode:child contextManager:cmm baseID:baseID];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }

            default:
                break;
        }
    }
}

- (void)contextMenuItemClicked:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager_v2
    // The command ID is stored in the tag
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManager.is_valid()) {
            _contextMenuManager->execute_by_id(commandID);
        }
    });
}

- (void)contextMenuItemClickedV1:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager (v1)
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManagerV1.is_valid()) {
            _contextMenuManagerV1->execute_by_id(commandID);
        }
    });
}

@end
