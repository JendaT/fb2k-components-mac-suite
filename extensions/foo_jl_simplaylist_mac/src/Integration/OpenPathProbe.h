//
//  OpenPathProbe.h
//  foo_simplaylist_mac
//
//  Interface of the open-path probe to the rest of the component. The whole file
//  is empty without SIMPLAYLIST_PROBE. See docs/OPEN_PATH_PROBE.md.
//
//  The probe reaches a panel only through PanelProbe.h, which reads core's models by
//  core/simplaylist/fb2k/PanelAccess.h.
//

#pragma once

#if SIMPLAYLIST_PROBE

#import <Cocoa/Cocoa.h>

#include "../Core/OpenPathTimers.h"

#include <functional>
#include <string>

@class SimPlaylistPanelList;

namespace spl_probe {

// Writes the draw record (draw_r1, draw_r2, draw_r3, draw_r4, and in Grid draw_r5). Main thread, after draw_e, inside
// drawRect:.
void onDraw(SimPlaylistPanelList *view, NSRect dirtyRect);

// Counts one group's art result, for the next draw record. Main thread.
void noteArt(NSImage *image);

// One group's art in a draw: where it went and what it was, for the draw record and the reference shots.
// Main thread.
void noteArtRect(SimPlaylistPanelList *view, NSInteger group, NSRect rect, NSImage *image);

// A list begins to draw. What a provider's badge is looked up for (noteGroupBadgeAsked) and which group is sent to the
// providers (OpenPathTimers.h's noteGroupPrepared) until the next one is this list's. Main thread. The estimated trial
// reads them, against what's estimated at that moment.
void drawBegins(SimPlaylistPanelList *view);
void noteGroupBadgeAsked(NSInteger group);

// On a detection worker, before its first query. Stays here while the estimated trial wants the correction held, and
// goes on once it lets go or once cancelled says so, which at quit it does: see DetectionTokens.
void holdDetectionWorker(const std::function<bool()> &cancelled);

// The clip view's bounds have changed. Keeps what AppKit has prepared at the first scroll after a draw, for
// the next flush. Main thread.
void onScroll(SimPlaylistPanelList *view);

// Appends what the ring holds to the events file. Main queue. trialHeader, if not
// null, is written first, with the load average beside it.
void flush(const char *trialHeader);

// A "# <tag>\t<t_ns>\t<text>" line, written at once, once the interlock has passed: what the recorders write that stand
// in for playback in a probe build (K2, D230): the play router's start hook (router_start), and in an armed build
// SdkPlaylistHost's default action (default_action) and play/pause (play_pause). text holds no name and no path. Main
// thread.
void noteRecorded(const char *tag, const std::string &text);

// The welcome sheet's coordinator's lines (Integration/WelcomeCoordinator.mm, Z5): welcome_check, welcome_shown and
// welcome_end, as "# <tag>\t<t_ns>\t<text>", once the interlock has passed. Kept in memory with their time and written
// by the next flush: the first comes inside a cold trial's open, where nothing waits for a file. text holds no name and
// no path. Main thread. From Z6, every config write the component makes from a welcome_shown to the next welcome_end is
// kept too (the overlay's write hooks, by name or family), and that welcome_end adds "# welcome_writes keys=" with them.
void noteWelcome(const char *tag, const std::string &text);

// Z6's negative control (p8-design L5): the plan's "welcome_fault": "extra_write". The welcome coordinator then makes Skip
// write display_size too, a value other than the one read when the sheet showed, before welcome_seen, so the welcome
// trial's verdict must fail on it. Main thread.
bool welcomeFaultExtraWrite();

// N11 (p9-design P9-1): the plan's "browsing_offered": true, the negative control of measure_open_path.sh --browsing-hidden.
// PlayRouterService.mm's browsingModeRead then reads the stored switch as a build that offers Browsing would, so the run
// reads 1 where the stored key holds 1 and must fail the browsing_hidden verdict. Set before the router's start hop (on_init,
// from the plan); false without the field, and in every launch that isn't armed. Any thread.
bool browsingOfferedByPlan();

// P9-8 (p9-design N15): the plan's "own_window", the header sort's A/B (measure_open_path.sh --sort --own-window). True, the
// shipped behaviour, without the field and in every launch that isn't armed; false with "own_window": false, and then a header
// sort and its undo aren't the session's own reorder, so their flushes keep the old groups until validation as P9-7's did.
// Main thread.
bool ownWindowByPlan();

// S6 (p9s-design section 6): the plan's "status_fault": "nocoalesce", the status trial's negative control. The status line
// host then reads every change at once (core/simplaylist/StatusLineModel.h's Coalescer at interval 0), so the storm's reads must break
// the verdict's bound. Read when the host enumerates its providers, after on_init; false without the field, and in every
// launch that isn't armed. Main thread.
bool statusNocoalesce();

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
