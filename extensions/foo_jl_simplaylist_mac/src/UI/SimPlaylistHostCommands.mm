//
//  SimPlaylistHostCommands.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistHostCommands.h"
#include "../Integration/SDKGuard.h"

#include <SDK/menu_helpers.h>

@implementation SimPlaylistHostCommands {
    // Each has to stay for execute_by_id to work.
    contextmenu_manager_v2::ptr _manager;
    contextmenu_manager::ptr _managerV1;
    // The v2 manager's tree, kept while its menu is up: the SDK doesn't say whether a pick needs it.
    menu_tree_item::ptr _root;
}

- (nullable NSArray<NSMenuItem *> *)itemsForTracks:(metadb_handle_list_cref)tracks {
    _root.release();
    _manager.release();
    _managerV1.release();

    NSMenu *made = [[NSMenu alloc] initWithTitle:@""];
    made.autoenablesItems = NO;
    _manager = contextmenu_manager_v2::tryGet();
    if (_manager.is_valid()) {
        _manager->init_context(tracks, 0);
        _root = _manager->build_menu();
        if (!_root.is_valid()) return nil;
        [self buildNSMenu:made fromMenuItem:_root contextManager:_manager];
    } else {
        _managerV1 = contextmenu_manager::g_create();
        _managerV1->init_context(tracks, 0);
        contextmenu_node *root = _managerV1->get_root();
        if (!root) return nil;
        [self buildNSMenuFromNode:made parentNode:root contextManager:_managerV1 baseID:0];
    }
    NSArray<NSMenuItem *> *items = [made.itemArray copy];
    [made removeAllItems];
    return items;
}

- (void)menuClosed {
    _root.release();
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
        if (_manager.is_valid()) {
            _manager->execute_by_id(commandID);
        }
    });
}

- (void)contextMenuItemClickedV1:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager (v1)
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_managerV1.is_valid()) {
            _managerV1->execute_by_id(commandID);
        }
    });
}

@end
