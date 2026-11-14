//
//  SimPlaylistRowProvider.h
//  foo_simplaylist_mac
//
//  What a panel's rows show that the view doesn't hold: each group's cover from memory and the panel's plan for the art
//  cache (docs/ART_LOADING.md), the decorator providers' row and group decorations (DecorationCoordinator, which this
//  owns), and each row's column values (SimPlaylistColumnsController). Moved from SimPlaylistController.mm verbatim
//  (B10r): the same reads in the same order, the same timers and console lines. Until the view's data source is split
//  from its delegate (B8b), the controller forwards the view's six draw-time calls here under the same selectors.
//
//  SDK. Main thread only. One a panel, owned by its controller, whose dealloc calls -detach first.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "../Core/PlaylistHost.h"

#include <memory>
#include <vector>

namespace simplaylist {
class PlaylistViewportSession;
class SdkPlaylistHost;
}  // namespace simplaylist

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;
@class GroupDecoration;
@class RowDecoration;
@class SimPlaylistColumnsController;
@class SimPlaylistView;

@interface SimPlaylistRowProvider : NSObject

// view and columns: the panel's, held weakly. host: the panel's, for the number of the playlist on screen. session: the
// panel's, which its controller owns: read for the playlist on screen and whether a restore is pending, never written.
// activePlaylist: the panel's gate (the controller's -resolveActivePlaylist:), YES with the host's number for the
// playlist on screen while it's the active one, NO when there's none or it isn't active.
// Starts hearing the art cache's answers (SimPlaylistArtChangedNotification), then makes the decorator coordinator.
- (instancetype)initWithView:(SimPlaylistView *)view
                     columns:(SimPlaylistColumnsController *)columns
                        host:(std::shared_ptr<simplaylist::SdkPlaylistHost>)host
                     session:(const simplaylist::PlaylistViewportSession *)session
              activePlaylist:(BOOL (^)(t_size *outPlaylist))activePlaylist NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The panel is going: the first call in its controller's dealloc. Its delayed redraws are cancelled, it stops hearing
// the art cache, the cache forgets its plan, the decorator providers' callbacks go, and the view, the columns, the host,
// the session and the gate are let go of. A hop or a decoration answer still to come does nothing.
- (void)detach;

// Row decorator providers (intake doc 04 Part A). nil when zero providers are registered: the guard for the whole
// decoration path, and then the panel leaves the view's decorationsEnabled NO.
@property (nonatomic, readonly, nullable) DecorationCoordinator *decorationCoordinator;

// The view's draw-time calls (SimPlaylistViewDelegate), forwarded by the controller until B8b.
- (nullable NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForPlaylistIndex:(NSInteger)playlistIndex;
- (nullable NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtPlaylistIndex:(NSInteger)playlistIndex;
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration;
- (nullable RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForPlaylistIndex:(NSInteger)playlistIndex;
- (nullable GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroupIndex:(NSInteger)groupIndex;
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange;

// What the panel's session tells it, through the controller.

// A push of other groups is about to land, not the same ones under new settings: group badges go by group index, which
// can now mean another group, and answers still in flight are dropped.
- (void)groupsChanged;
// The view has taken new rows. The prepared range counts rows, so it goes with them.
- (void)rowsReplaced;
// An open's caches by row: queue positions go by track number, so any open can move them, not only a switch, and
// decoration bindings go by playlist position.
- (void)rowsMayHaveMoved;
// An edit's refresh: rows may name other tracks, so the values and decorations kept by row or by index go.
- (void)editFinished;
// The metadb's changed tracks found in the list on screen (speed design 8.5, M11). Decorations go for those tracks, and
// only those, unless an edit's refresh has dropped them all since (L10, D42).
- (void)tracksChanged:(const simplaylist::TrackList &)tracks
          atPositions:(const std::vector<simplaylist::IndexRange> &)positions
              byTrack:(BOOL)byTrack;
// The outgoing playlist's art is no use now, and a restore can hold off the next plan.
- (void)leftPlaylist;
// The view now shows what art should be asked for, and no draw has asked while the position wasn't final.
- (void)restoreDidEnd;

@end

#if SIMPLAYLIST_PROBE
// What the controller's OpenPathProbe category forwards. Compiled out of normal builds.
@interface SimPlaylistRowProvider (OpenPathProbe)
// For the panel's -probeDetachFromHost: stops hearing the art cache, for good, and the cache forgets this panel.
- (void)probeDetachFromHost;
// What memory has for a group's cover, with no plan touched and nothing asked for. Neither: no answer yet.
- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt;
// A draw found a key neither held nor wanted, and it may be showing another size meanwhile.
- (BOOL)probeArtPlanStale;
- (BOOL)probeArtSizeHolding;
// An answer has come and the 16 ms batch hasn't fired yet.
- (BOOL)probeArtRedrawScheduled;
@end
#endif

NS_ASSUME_NONNULL_END
