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
#include "../Core/GroupLayout.h"

namespace simplaylist {
struct PlaylistChanges;
}

NS_ASSUME_NONNULL_BEGIN

@class SimPlaylistView;

@interface SimPlaylistController : NSViewController

@property (nonatomic, readonly) SimPlaylistView *playlistView;

// Playlist event handlers (called from PlaylistCallbacks)
- (void)handlePlaylistSwitched;
// What the active playlist's item callbacks and the metadb's said since the last flush, the same for
// every panel. changedTracks is null when no metadb note came.
- (void)applyPlaylistChanges:(const std::shared_ptr<const simplaylist::PlaylistChanges> &)changes
               changedTracks:(const std::shared_ptr<const metadb_handle_list> &)changedTracks;
// A playlist was created, removed or the tab order rearranged. Numbers have moved, and the active
// playlist may be another one by now.
- (void)handlePlaylistSetChanged;
- (void)handleSelectionChanged;
- (void)handleFocusChanged:(NSInteger)from to:(NSInteger)to;

// Playback event handlers
- (void)handlePlaybackNewTrack:(metadb_handle_ptr)track;
- (void)handlePlaybackStopped;

// Queue event handlers
- (void)handleQueueChanged;

// Rebuild the view from current playlist
- (void)rebuildFromPlaylist;

// For on_quit: a column gesture that hasn't ended is stored now.
- (void)storeColumnGestureForQuit;

// For on_quit: the current playlist's position is stored now. Layouts are flushed after this.
- (void)persistPositionForQuit;

// Stop any running group detection (called at shutdown, after the save above)
- (void)cancelGroupDetection;

// For on_quit, after the saves: lets go of the list it holds, and with it the host's handles.
- (void)releaseTracksForQuit;

// For the background builder (N1), on main. The spec this panel's layouts are detected under, and whether it's idle:
// no job of its own out, no window up, no lookup of changed tracks out.
- (simplaylist::GroupSpec)backgroundBuildSpec;
- (BOOL)isIdleForBackgroundBuild;

@end

#if SIMPLAYLIST_PROBE
// What Integration/OpenPathProbe.mm reads from the controller, and the only way it
// reads it. Compiled out of normal builds. Code that moves keeps this working.
@interface SimPlaylistController (OpenPathProbe)
// The viewport's position, from -[SimPlaylistView anchorIndex:offset:]. NO when there is none.
- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset;
// The position this playlist would open at: the one held in memory, else its persisted
// one. NO when it has neither.
- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset;
// For the reference shots. The panel stops hearing the host and the settings, for good, so a
// shot panel next to it is the only one that rebuilds. It stays on screen as it is.
- (void)probeDetachFromHost;
// No scrollers: their style is a system preference, and an overlay's fade would be in a shot.
- (void)probeRemoveScrollers;
- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset;
- (void)probeScrollToTop;
// A draw found a key neither held nor wanted, and it may be showing another size meanwhile.
- (BOOL)probeArtPlanStale;
- (BOOL)probeArtSizeHolding;
// An answer has come and the 16 ms batch hasn't fired yet.
- (BOOL)probeArtRedrawScheduled;
// The scroll position moves by this much, clamped to the list, as a scroll would.
- (void)probeScrollBy:(double)points;
- (double)probeScrollY;
// What memory has for a group's cover, with no plan touched and nothing asked for. Neither: no answer yet.
- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt;
// A detection job of this panel's is out, a rebuild's or an edit's, or a lookup of changed tracks (S20). An edit
// can start either with no rebuild.
- (BOOL)probeEditWorkPending;
// The knob trial (S23): the knob test reads held, as if the scroller's knob were held, until NO, which lets go of it
// as NSScrollViewDidEndLiveScrollNotification does, and takes what waited. A real drag would need the window key.
- (void)probeSetKnobHeld:(BOOL)held;
// An answer came back while it was held, and waits for the release.
- (BOOL)probeKnobWaiting;
@end
#endif

NS_ASSUME_NONNULL_END
