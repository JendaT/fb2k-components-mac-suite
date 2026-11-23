//
//  StatusHost.h
//  foo_simplaylist_mac
//
//  The status line host (p9s-design section 3, S5, with corrections C1 to C3 and C7): reads the jl_status_provider
//  services of shared/jl_status_api.h and shows the first one's line in a status pill (UI/SimPlaylistStatusPill.h) on one
//  panel, and its operations in the pill's popover. Core/StatusLineModel.h decides what is read, which line shows, when a
//  change is read, which panel gets the pill and what each event does; this side calls the providers and the panels.
//
//  One host per process, never destroyed (D2):
//  - Nothing is asked of any provider before the first draw: the first registered panel's first draw queues one main hop,
//    and that hop enumerates the providers, registers one callback adapter with each (never freed: a provider may still
//    call it after it is unregistered), writes a console line when there are any, and makes the first read.
//  - With no provider, that hop is the only thing the host ever queues: every hook below returns after one atomic check,
//    before any dispatch_async, and no pill, observer or tracking area is added to a panel (D3, C7). The panels draw as
//    they did before the host existed.
//  - A provider's callback, from any thread, queues one main hop at a time; on main the changes are read at most once per
//    250 ms after the first (StatusLineModel.h's Coalescer, D4), each read inside runGuarded, a throw counting as false.
//  - The panel rule (D6, D7) is applied on every read and at each hook below (D8), from the facts of the registered panels
//    (-[SimPlaylistController(Status) statusFactsWithActive:]); a panel the registry doesn't have, as the probe's detached
//    ones, is never the pill's. The host holds the pill's panel weakly (C3).
//  - While the popover is open the pill stays on its panel and the popover's rows are read on every read (D9).
//
//  Main thread unless noted. Uses the SDK; the rules are tested in Tests/StatusLineModelTests.cpp and the pill in
//  Tests/SimPlaylistStatusPillTests.mm.
//

#pragma once

#import <Foundation/Foundation.h>

@class SimPlaylistController;

NS_ASSUME_NONNULL_BEGIN

// A panel's view has drawn for the first time (-[SimPlaylistController(Status) playlistViewDidFirstDraw:]): whether its
// controller queues the one main hop that calls simplaylistStatusPanelDrew. Yes for the first panel to draw in the
// process, which the hop enumerates for, and for every panel once there are providers; no with none found, and once
// quitting. Any thread.
bool simplaylistStatusWantsFirstDraw();

// That hop: the first one enumerates the providers, once a registered panel has drawn (a hop for a panel the registry
// doesn't have gives the next first draw its turn); with providers, the panel rule is applied again and the line read
// again through the coalescer. Nothing once quitting.
void simplaylistStatusPanelDrew(SimPlaylistController *_Nullable controller);

// simplaylistStatusPanelsChanged one main hop from now, only while there are providers (C7): from the active playlist's
// switch and the playlist set's change (PlaylistCallbacks.mm, after their panels' hop), from a controller's dealloc and
// from SimPlaylistViewRevealedNotification. Nothing is queued before the providers are enumerated, with none, or once
// quitting. Any thread.
void simplaylistStatusQueuePanelsChanged();

// The panel rule applied again (D8), the pill moving with its last line, and the line read again through the coalescer
// (section 5). Nothing with no provider, or once quitting.
void simplaylistStatusPanelsChanged();

// From SimPlaylistCallbackManager::shutdownCallbacks, right after stopWelcome(): the host stops, the popover closes, the
// adapter is unregistered from each provider and the providers are dropped. No provider is called after this, and no
// hop or timer still queued does anything.
void simplaylistStopStatusForQuit();

// The pill's delegate calls (UI/SimPlaylistStatusPill.h), as the panel's controller forwards them: the popover opening
// (its items read for it), closed (the panel rule applied and the line read again), and the pill's panel going away (C3:
// the pill hides, the popover closes, and the rule is applied one hop later, once the panel reads as gone).
void simplaylistStatusPillWillOpen(SimPlaylistController *controller);
void simplaylistStatusPillDidClose(SimPlaylistController *controller);
void simplaylistStatusPillPanelGone(SimPlaylistController *controller);

NS_ASSUME_NONNULL_END
