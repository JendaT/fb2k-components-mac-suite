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

// Writes the draw record (draw_r1, draw_r2, draw_r3). Main thread, after draw_e.
void onDraw(SimPlaylistView *view, NSRect dirtyRect);

// Counts one group's art result, for the next draw record. Main thread.
void noteArt(NSImage *image);

// One group's art in a draw, for the reference shots: where it went and what it was.
// Does nothing unless view is the shot panel's. Main thread.
void noteArtRect(SimPlaylistView *view, NSRect rect, NSImage *image);

// Appends what the ring holds to the events file. Main queue. trialHeader, if not
// null, is written first, with the load average beside it.
void flush(const char *trialHeader);

}  // namespace spl_probe

#endif  // SIMPLAYLIST_PROBE
