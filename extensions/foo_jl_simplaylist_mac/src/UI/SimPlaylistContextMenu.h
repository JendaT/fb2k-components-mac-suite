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

// Sets the rating of these tracks, 1-5 or 0 for none, in each playback statistics component that has it enabled: by running
// the Rating command of foo_playcount ("Playback Statistics > Rating") and of foo_ultimate_playcount ("Ultimate Playcount >
// Rating") from the track menu, whichever of the two are there, so it is stored where each stores ratings. Neither has an API
// for it, and a file's tags are never written from here. Returns how many components were reached; 0 when neither is enabled
// or its menu has no command for the rating (the console lists the names it found, Core/RowsRating.h's ratingMenuItem).
- (NSUInteger)setRating:(int)rating forHandles:(metadb_handle_list_cref)handles;

// Loves or unloves these tracks in foo_ultimate_playcount, the only one with a loved mark, by running its Love or Unlove
// command from the track menu; never in a file's tags. YES if the command was found and run; NO, with a note in the console,
// when foo_ultimate_playcount isn't enabled.
- (BOOL)setLoved:(BOOL)loved forHandles:(metadb_handle_list_cref)handles;

@end

NS_ASSUME_NONNULL_END
