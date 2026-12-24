//
//  SimPlaylistController+Status.h
//  foo_simplaylist_mac
//
//  The panel's side of the status line (p9s-design sections 3 and 5, S5, with C3 and C7): what the status line host
//  (Integration/StatusHost.h) reads of a panel and does to it. The view's first draw sets the panel's draw order and, when
//  the host wants it, queues the one hop that tells the host; the host reads the panel's facts for the panel rule, and
//  shows its line on the panel's status pill, made here at the first line (D3), or hides it. The panel is the pill's
//  delegate, and passes what the pill says to the host.
//
//  With no provider, nothing here runs but the draw order's one write at the first draw: no pill, no observer.
//
//  SDK-free, as SimPlaylistController.h is: check_sdk_free compiles it alone.
//

#pragma once

#import "SimPlaylistController.h"
#import "SimPlaylistStatusPill.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/StatusLineModel.h"
#include "../Core/CoreNames.h"

#include <optional>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistController (Status) <SimPlaylistStatusPillDelegate>

// The panel's draw order: from 1, in the order the panels first drew, never reused; kNoPanel (0) before its first draw.
// The host's id for the panel (core/simplaylist/StatusLineModel.h's PanelId).
- (simplaylist::status::PanelId)statusDrawOrder;

// The panel rule's facts (D6, D7), active being the host's active playlist, read once by the host for all panels: drawn
// once; visible (its view in a visible window, with no hidden ancestor, as the welcome sheet's coordinator reads it);
// jl_chrome=none; following the active playlist; showing it (following it, or the playlist on screen is active); in the
// key window.
- (simplaylist::status::PanelFacts)statusFactsWithActive:(const std::optional<simplaylist::PlaylistRef> &)active;

// The pill shows line, dimmed when stale, made at the first call above the scroll view in the panel's root, with this
// panel as its delegate. The pill asks for a redraw only when what it shows changed (D5).
- (void)statusShowLine:(const simplaylist::status::Line &)line stale:(BOOL)stale;
// The pill hides, its popover closing first if open; nothing when it was never made.
- (void)statusHidePill;
// The pill, nil until the first line.
- (nullable SimPlaylistStatusPill *)statusPillView;

@end

NS_ASSUME_NONNULL_END
