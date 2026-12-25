//
//  SimPlaylistController+Binding.h
//  foo_simplaylist_mac
//
//  The controller's binding glue (p7-design 3.1, 3.9), in SimPlaylistController+Binding.mm: from W7 the band of a panel
//  that shows a playlist by jl_bind=guid (UI/SimPlaylistRoleBand.h, D224), and from W14 a role panel's (jl_bind=role:browser,
//  role:nowplaying): its band's states (core/simplaylist/RolePanelPlan.h), its target's invalidation, the router's "browsing changed"
//  event (K4), the ensure one hop after its open (K17), and its band's buttons. From W17 Now Playing's "Playing from" and
//  the band's [Save] with its "Saved as ..." note (D224). The band itself, made in -loadView where
//  core/simplaylist/PanelHostParams.h's showsBand holds, and the state the probe reads, are SimPlaylistController+Private.h's ivars.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone, plain and as the probe build.
//

#pragma once

#import "SimPlaylistController.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (Binding)

// The band says what the panel shows now (core/simplaylist/RoleBandText.h). A guid panel's: the playlist on screen by its name, one
// playlist_get_name, or "Playlist not found" when there's none or it's gone (D205). A role panel's: core/simplaylist/RolePanelPlan.h's
// state, with the label of the list its playlist holds (one origin read, and K18's count and order check), and the
// state's button. Nothing for a panel with no band. From the panel side's showing(), which every open reaches, an empty
// playlist's and a gone one's included, from a rename, and for a role panel from the events below. Main thread.
- (void)refreshBand;

// A playlist a bound panel shows was renamed (the bound callback's, PlaylistCallbacks.mm): this panel's band reads the
// name again if that's the playlist on screen. Main thread.
- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref;

// From -loadView, before the first open: a role panel starts hearing the router's "browsing changed" event (K4). Nothing
// for any other panel here; every panel hears it for its echo (-handleBrowsingChangedEcho:, SimPlaylistController.mm).
- (void)roleBindWillLoad;

// From -loadView, after the first open: a role panel asks for its playlist one hop later (ensure, PanelOpen, where D211
// allows: core/simplaylist/RolePanelPlan.h), never from inside the open (K17). Nothing for any other panel.
- (void)roleBindDidLoad;

// A playlist was created, removed or moved (-handlePlaylistSetChanged): a role panel's target asks the router again at
// its next resolve. Nothing for any other panel.
- (void)roleTargetInvalidate;

// After a flush: a role panel whose playlist is in it reads its band again (its origin, K18). Nothing for any other panel.
- (void)refreshRoleBandForChanges:(const simplaylist::PlaylistChanges &)changes;

// A new track or a stop (W17): a Now Playing role panel reads its band again, "Playing from" while its playlist plays and
// "Now Playing" once it doesn't (D224). Nothing for any other panel.
- (void)refreshBandForPlayback;

// A Browser panel the user can see (unified-search design S21, 2.4): bound to role:browser, the embedded Browser of a
// jl_search included, its view in a visible window, neither it nor an ancestor hidden (a hidden shell page's isn't) and
// some of it not clipped away (a pane collapsed to no size doesn't count). Main thread.
- (BOOL)isVisibleBrowserPanel;
// The same of its place on screen alone, whatever the panel shows.
- (BOOL)isOnScreen;

@end

// Whether any panel in the process is one (S21): Show in Browser is offered, and Option+Return shows, only then. A
// jl_search with jl_browser=none has no panel of its own, so it doesn't count. Main thread.
BOOL SimPlaylistVisibleBrowserPanelExists(void);

// The same, or any other panel on screen that shows the Browser playlist now, one that follows the active playlist among
// them: where a navigation clicked in such a panel can land (S50). Main thread.
BOOL SimPlaylistBrowserOnScreen(void);

// Whether a view is in a panel that shows the Browser playlist, its header, band and scrollers included: where a click, a
// key or the focus is the user acting in the Browser (S43, K2). Main thread.
BOOL SimPlaylistViewIsInBrowserPanel(NSView *_Nullable view);

NS_ASSUME_NONNULL_END
