//
//  SimPlaylistRowProvider.h
//  foo_simplaylist_mac
//
//  What a panel's rows show that the view doesn't hold: each group's cover from memory and the panel's plan for the art
//  cache (docs/ART_LOADING.md), the decorator providers' row and group decorations (DecorationCoordinator, which this
//  owns), and each row's column values (SimPlaylistColumnsController). Moved from SimPlaylistController.mm verbatim
//  (B10r): the same reads in the same order, the same timers and console lines. The Rows style's text, through the
//  same columns controller, came later (p6-design Y5). The view's data source (SimPlaylistViewDataSource): its
//  controller sets it on the view.
//
//  SDK. Main thread only. One a panel, owned by its controller, whose dealloc calls -detach first.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "SimPlaylistView.h"
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistHost.h"
#include "../Core/CoreNames.h"

#include <memory>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
class PlaylistViewportSession;
JL_COMPONENT_END
namespace simplaylist {
class SdkPlaylistHost;
}  // namespace simplaylist

NS_ASSUME_NONNULL_BEGIN

@class DecorationCoordinator;
@class SimPlaylistColumnsController;

@interface SimPlaylistRowProvider : NSObject <SimPlaylistViewDataSource>

// view and columns: the panel's, held weakly. host: the panel's, for the number of the playlist on screen. session: the
// panel's, which its controller owns: read for the playlist on screen and whether a restore is pending, never written.
// activePlaylist: the panel's gate (the controller's -resolvePanelPlaylist:), YES with the host's number for the
// playlist on screen while it's the panel's (the active one, or a bound panel's target), NO when there's none or it isn't.
// textPlaylist: the host's number for the playlist the column values and the Rows text are formatted in, SIZE_MAX for
// none: a bound panel's (p7-design 3.3). nil, as for every other panel: the active playlist, get_active_playlist(), as
// before.
// Starts hearing the art cache's answers (SimPlaylistArtChangedNotification), then makes the decorator coordinator.
- (instancetype)initWithView:(SimPlaylistView *)view
                     columns:(SimPlaylistColumnsController *)columns
                        host:(std::shared_ptr<simplaylist::SdkPlaylistHost>)host
                     session:(const simplaylist::PlaylistViewportSession *)session
              activePlaylist:(BOOL (^)(t_size *outPlaylist))activePlaylist
                textPlaylist:(nullable t_size (^)(void))textPlaylist NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The panel is going: the first call in its controller's dealloc. Its delayed redraws are cancelled, it stops hearing
// the art cache, the cache forgets its plan, the decorator providers' callbacks go, and the view, the columns, the host,
// the session and the gate are let go of. A hop or a decoration answer still to come does nothing.
- (void)detach;

// Row decorator providers (intake doc 04 Part A). nil when zero providers are registered: the guard for the whole
// decoration path, and then the panel leaves the view's decorationsEnabled NO.
@property (nonatomic, readonly, nullable) DecorationCoordinator *decorationCoordinator;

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
