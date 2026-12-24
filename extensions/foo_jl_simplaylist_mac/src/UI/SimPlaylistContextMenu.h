//
//  SimPlaylistContextMenu.h
//  foo_simplaylist_mac
//
//  The track context menu: with Browsing on, Go to Album, Go to Artist and Go to
//  (its year, BPM and genres, S48) of the clicked track (K6) and Show in Browser (W16); Reload Info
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
#include "simplaylist/BrowserLinks.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;
@class PlaylistCommands;
@class SimPlaylistGoToTag;
@class SimPlaylistSourceItem;

@protocol SimPlaylistContextMenuHost <NSObject>
- (void)contextMenuRemoveSelection;
// Go to Album and Go to Artist (S43, K6) for the clicked track: the item's title, nil to leave it out; and its action.
- (nullable NSString *)contextMenuGoToTitleOfKind:(BrowserLinks::LinkKind)kind forTrack:(const metadb_handle_ptr &)track;
// The Go to submenu's items (S48), empty for none.
- (NSArray<SimPlaylistGoToTag *> *)contextMenuGoToTagsForTrack:(const metadb_handle_ptr &)track;
// The items of the track's own source (S50), empty for none, and their action.
- (NSArray<SimPlaylistSourceItem *> *)contextMenuSourceItemsForTrack:(const metadb_handle_ptr &)track;
- (void)contextMenuGoToSource:(SimPlaylistSourceItem *)item fromTrack:(const metadb_handle_ptr &)track;
// value: which genre, "" for the other kinds.
- (void)contextMenuGoTo:(BrowserLinks::LinkKind)kind value:(NSString *)value fromTrack:(const metadb_handle_ptr &)track;
// Show in Browser (W16): the view's selection at the click into the router's Browser, through the commands. The menu
// offers it only while the commands' -mayShowInBrowser holds and a Browser panel the user can see exists (S21).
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

// handles: the tracks the menu acts on, the selection. clickedTrack: the one under the mouse, which the Go to items are
// for; null on empty space.
- (void)showForHandles:(metadb_handle_list_cref)handles
          clickedTrack:(const metadb_handle_ptr &)clickedTrack
               atPoint:(NSPoint)point
                inView:(NSView *)view;

#if SIMPLAYLIST_PROBE
// The menu -showForHandles:clickedTrack:atPoint:inView: pops up, built and not shown.
- (nullable NSMenu *)menuForHandles:(metadb_handle_list_cref)handles clickedTrack:(const metadb_handle_ptr &)clickedTrack;
#endif

@end

NS_ASSUME_NONNULL_END
