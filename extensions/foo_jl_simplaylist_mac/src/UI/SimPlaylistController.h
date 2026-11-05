//
//  SimPlaylistController.h
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

#pragma once

#import <Cocoa/Cocoa.h>
#include <memory>
#include "../fb2k_sdk.h"

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistView;

@interface SimPlaylistController : NSViewController

@property (nonatomic, readonly) SimPlaylistView *playlistView;

// Playlist event handlers (called from PlaylistCallbacks)
- (void)handlePlaylistSwitched;
- (void)handleItemsAdded:(NSInteger)base count:(NSInteger)count addedHandles:(std::shared_ptr<metadb_handle_list>)handles;
- (void)handleItemsRemoved:(NSInteger)newCount;
- (void)handleItemsReordered;
// A playlist was created, removed or the tab order rearranged, so every raw
// playlist index this controller caches may now point at a different playlist.
- (void)handlePlaylistSetChanged;
- (void)handleSelectionChanged;
- (void)handleFocusChanged:(NSInteger)from to:(NSInteger)to;
- (void)handleItemsModified;

// Scroll/visibility event handlers
- (void)handleEnsureVisible:(NSInteger)playlistIndex;

// Playback event handlers
- (void)handlePlaybackNewTrack:(metadb_handle_ptr)track;
- (void)handlePlaybackStopped;

// Queue event handlers
- (void)handleQueueChanged;

// Metadb event handlers — fires when tags are read/updated in background
- (void)handleMetadbChanged:(std::shared_ptr<metadb_handle_list>)changed;

// Rebuild the view from current playlist
- (void)rebuildFromPlaylist;

// Save group cache for current playlist (synchronous, for shutdown)
- (void)saveGroupCacheForCurrentPlaylist;

// Stop any running group detection (called at shutdown, after the save above)
- (void)cancelGroupDetection;

@end

NS_ASSUME_NONNULL_END
