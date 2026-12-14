//
//  SimPlaylistContextMenu.h
//  foo_simplaylist_mac
//
//  The track context menu: with Browsing on, Show in Browser (W16); Reload Info
//  and its progress rows, Remove, the Sort submenu, the host's Display Style
//  submenu, the host's commands, decorator actions and Focus Playing Now, which
//  a bound panel offers only for its own playlist. SimPlaylist's own items and
//  their order are UI/SimPlaylistTrackMenu.h's, SDK-free; this object reads
//  what they need, appends the host's commands from the SDK and runs their
//  actions. The Sort submenu's state and its entries, and Show in Browser, go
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
// Show in Browser (W16): the view's selection at the click into the router's Browser, through the commands. The menu
// offers it only while the commands' -mayShowInBrowser holds.
- (void)contextMenuShowSelectionInBrowser;
// Center this track, switching to its playlist first if another one is on screen. A bound panel centres only its own
// playlist and switches to none.
- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist;
// Whether Focus Playing Now may go to the track playing in this playlist from this panel: always for a panel that follows
// the active playlist, and for a bound panel only while the playlist on screen is that one (p7-design 3.3).
- (BOOL)contextMenuMayFocusPlayingIn:(t_size)playlist;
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

// Sets the rating of these tracks, 1-5 or 0 for none, by running the host's own Rating command for it (the Playback
// Statistics rating submenu of the track menu), so it is stored wherever the host stores ratings. YES if a command was
// found and run; NO, with the submenu's item names in the console, if the host's menu has no Rating submenu or none of
// its items stands for that rating (Core/RowsRating.h's ratingMenuItem).
- (BOOL)setRating:(int)rating forHandles:(metadb_handle_list_cref)handles;

@end

NS_ASSUME_NONNULL_END
