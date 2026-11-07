//
//  OpenPathProbe.h
//  foo_simplaylist_mac
//
//  Interface of the open-path probe to the rest of the component. The whole file
//  is empty without SIMPLAYLIST_PROBE. See docs/OPEN_PATH_PROBE.md.
//
//  The probe reaches the controller and the view only through the OpenPathProbe
//  categories declared in SimPlaylistController.h and SimPlaylistView.h.
//

#pragma once

#if SIMPLAYLIST_PROBE

#import <Cocoa/Cocoa.h>

#include "../Core/OpenPathTimers.h"

@class SimPlaylistView;

namespace spl_probe {

// Writes the draw record (draw_r1, draw_r2, draw_r3, draw_r4). Main thread, after draw_e, inside drawRect:.
void onDraw(SimPlaylistView *view, NSRect dirtyRect);

// Counts one group's art result, for the next draw record. Main thread.
void noteArt(NSImage *image);

// One group's art in a draw: where it went and what it was, for the draw record and the reference shots.
// Main thread.
void noteArtRect(SimPlaylistView *view, NSInteger group, NSRect rect, NSImage *image);

// The clip view's bounds have changed. Keeps what AppKit has prepared at the first scroll after a draw, for
// the next flush. Main thread.
void onScroll(SimPlaylistView *view);

// Appends what the ring holds to the events file. Main queue. trialHeader, if not
// null, is written first, with the load average beside it.
void flush(const char *trialHeader);

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
