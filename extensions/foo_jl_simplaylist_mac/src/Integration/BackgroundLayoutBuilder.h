//
//  BackgroundLayoutBuilder.h
//  foo_simplaylist_mac
//
//  The process's background builder (core/simplaylist/BackgroundBuilder.h says what it builds and when) over the panels
//  and the process's layout cache. In an armed probe it's off unless the plan turns it on, so a timing trial or a shot
//  never has it running.
//
//  Main thread, but for what's marked otherwise.
//

#pragma once

#include "simplaylist/BackgroundBuilder.h"
#include "../Core/CoreNames.h"

#include <cstddef>
#include <optional>
#include <string>

namespace simplaylist {

// Never destroyed.
JL_HIDDEN BackgroundBuilder *backgroundBuilder();

// A panel opened a list or refreshed the one it has: activity. The first one starts the clock on the builder's delay.
// A build of that playlist stops, as the panel's own detection saves it.
void backgroundBuilderNoteOpen(const std::optional<PlaylistRef> &ref);

// A scroll or a playback start. Cheap, as a scroll calls it on every move. Any thread.
void backgroundBuilderNoteActivity();

// An item event on that playlist, from inside the host's callback: a build of it stops, and it's tried again at the end
// of the pass, if it has tries left.
void backgroundBuilderNoteEdited(const PlaylistRef &ref);

// For on_quit, after the gate has closed: nothing is looked at again. A build reading sees the gate's flag at its next
// chunk, and leaves its place.
void stopBackgroundBuilderForQuit();

#if SIMPLAYLIST_PROBE

// For Integration/OpenPathProbe.mm. Turns the builder on in an armed probe, with the playlist of this name first in its
// pass if it's there. It still starts by its own rules.
void probeEnableBackgroundBuilder(const std::string &firstName);

struct BackgroundBuilderProbeState : BackgroundBuilder::Progress {
    bool enabled = false;
};
BackgroundBuilderProbeState probeBackgroundBuilderState();

#endif

}  // namespace simplaylist
