//
//  SimPlaylistMenuSearch.h
//  foo_simplaylist_mac
//
//  The main-menu item Cmd+F runs: foobar2000's search command, found by its title, since the host's own command for it
//  resolves but reports itself disabled and opens nothing (DEVLOG, M8). The walk goes one level down, through each top
//  item's submenu in menu order, and takes every item whose title has "search" in it, in any case, and that has an
//  action, enabled or not (D45). The controller runs the first one it finds; the probe's M8 step (OpenPathProbe.mm)
//  logs them all through the same walk. Tests/SimPlaylistMenuSearchTests.mm holds the rule.
//
//  AppKit only, no SDK. Main thread.
//

#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// A search item: its title has "search" in it, in any case, and it has an action. Enabled or not.
inline bool isSearchMenuItem(NSMenuItem *item) {
    return [item.title localizedCaseInsensitiveContainsString:@"search"] && item.action;
}

// Each search item in the submenus of menu's top items, in menu order. A top item itself is never one, nor is an item
// in a submenu's own submenus. Setting *stop ends the walk. Nothing for a nil menu.
inline void eachSearchMenuItem(NSMenu *_Nullable menu, void (NS_NOESCAPE ^visit)(NSMenuItem *item, BOOL *stop)) {
    for (NSMenuItem *topItem in menu.itemArray) {
        NSMenu *submenu = topItem.submenu;
        if (!submenu) continue;
        for (NSMenuItem *item in submenu.itemArray) {
            if (!isSearchMenuItem(item)) continue;
            BOOL stop = NO;
            visit(item, &stop);
            if (stop) return;
        }
    }
}

// The first search item: the one Cmd+F runs. nil when there's none.
inline NSMenuItem *_Nullable firstSearchMenuItem(NSMenu *_Nullable menu) {
    __block NSMenuItem *first = nil;
    eachSearchMenuItem(menu, ^(NSMenuItem *item, BOOL *stop) {
        first = item;
        *stop = YES;
    });
    return first;
}

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
