//
//  SimPlaylistContextMenu.h
//  foo_simplaylist_mac
//
//  The Mac's part of the track context menu: the host's commands, made from the SDK and run through it, the prompt of
//  "Sort by...", and showing it. The items around them and what those do are core/simplaylist/fb2k/PanelTrackMenu.h's.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/BrowserLinks.h"
#include "../Core/CoreNames.h"

JL_COMPONENT_BEGIN(simplaylist)
class PlaylistViewportSession;
JL_COMPONENT_END

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;
@class PlaylistCommands;

// What the menu asks of its panel, which it holds weakly.
@protocol SimPlaylistContextMenuHost <NSObject>
// Whether the Go to items lead anywhere now.
- (BOOL)contextMenuLinksLive;
- (void)contextMenuNavigate:(const BrowserLinks::Navigation &)go;
// The view's selection at the click.
- (void)contextMenuRemoveSelection;
- (void)contextMenuShowSelectionInBrowser;
@property (nonatomic, readonly, nullable) DecorationCoordinator *contextMenuDecorationCoordinator;
// The Display Style item with its submenu, a new one each time; nil for none.
- (nullable NSMenuItem *)contextMenuDisplayStyleItem;
@end

@interface SimPlaylistContextMenu : NSObject

// All but the host are held until -detach, which the panel calls before it lets go of them.
- (instancetype)initWithHost:(id<SimPlaylistContextMenuHost>)host
                    commands:(PlaylistCommands *)commands
                     session:(simplaylist::PlaylistViewportSession *)session NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (void)detach;

// clickedTrack: the one under the mouse; none on empty space.
- (void)showForHandles:(metadb_handle_list_cref)handles
          clickedTrack:(const metadb_handle_ptr &)clickedTrack
               atPoint:(NSPoint)point
                inView:(NSView *)view;

#if SIMPLAYLIST_PROBE
// The menu -showForHandles: would show, never shown.
- (nullable NSMenu *)menuForHandles:(metadb_handle_list_cref)handles clickedTrack:(const metadb_handle_ptr &)clickedTrack;
#endif

@end

NS_ASSUME_NONNULL_END
