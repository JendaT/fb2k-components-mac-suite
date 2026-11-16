//
//  SimPlaylistContextMenu.h
//  foo_simplaylist_mac
//
//  The track context menu: Reload Info and its progress rows, Remove, the Sort
//  submenu, the host's Display Style submenu, the host's commands, decorator
//  actions and Focus Playing Now. The Sort submenu's state and its entries go
//  through the panel's PlaylistCommands.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;
@class PlaylistCommands;

@protocol SimPlaylistContextMenuHost <NSObject>
- (void)contextMenuRemoveSelection;
// Center this track, switching to its playlist first if another one is on screen.
- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist;
@property (nonatomic, readonly, nullable) DecorationCoordinator *contextMenuDecorationCoordinator;
// The Display Style submenu's item (UI/SimPlaylistStyleMenu.h), a new one each call; it goes after the Sort submenu.
// nil for none.
- (nullable NSMenuItem *)contextMenuDisplayStyleItem;
@end

@interface SimPlaylistContextMenu : NSObject

// The host and the commands, both the panel's, are held weakly. Keep this object for
// the panel's lifetime: menu items target it, and execute_by_id needs the stored
// manager after the menu has closed.
- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host
                    commands:(PlaylistCommands *)commands NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)showForHandles:(metadb_handle_list_cref)handles atPoint:(NSPoint)point inView:(NSView *)view;

@end

NS_ASSUME_NONNULL_END
