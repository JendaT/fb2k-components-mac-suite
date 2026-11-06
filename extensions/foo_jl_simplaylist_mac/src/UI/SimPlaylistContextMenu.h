//
//  SimPlaylistContextMenu.h
//  foo_simplaylist_mac
//
//  The track context menu: Reload Info and its progress rows, Remove, the Sort
//  submenu, the host's commands, decorator actions and Focus Playing Now.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;

@protocol SimPlaylistContextMenuHost <NSObject>
// The playlist on screen, if it's still the active one. A menu action must not act
// on whichever playlist has inherited its index.
- (BOOL)contextMenuResolvePlaylist:(t_size *)outPlaylist;
- (void)contextMenuRemoveSelection;
// Center this track, switching to its playlist first if another one is on screen.
- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist;
@property (nonatomic, readonly, nullable) DecorationCoordinator *contextMenuDecorationCoordinator;
@end

@interface SimPlaylistContextMenu : NSObject

// The host is held weakly. Keep this object for the panel's lifetime: menu items
// target it, and execute_by_id needs the stored manager after the menu has closed.
- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (void)showForHandles:(metadb_handle_list_cref)handles atPoint:(NSPoint)point inView:(NSView *)view;

@end

NS_ASSUME_NONNULL_END
