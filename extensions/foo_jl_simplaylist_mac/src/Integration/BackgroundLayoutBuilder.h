//
//  BackgroundLayoutBuilder.h
//  foo_simplaylist_mac
//
//  N1: after launch, at low priority, the layout file of each playlist that has none, one at a time, so its first open
//  is a hit. Reads through GroupDetectionService's BackgroundDetection and writes through GroupCacheStore::writeBuilt.
//
//  What it builds and when is core/simplaylist/BackgroundBuildPolicy.h: one pass over the playlists as the host lists them, from
//  some seconds after the first panel's first open, once that list has its layout and its art in view, and only with a
//  spec every panel agrees on. A turn waits for quiet: no detection job out, and nothing for a few seconds since an
//  open, a scroll or a playback start. A running build pauses between chunks for the same, so an open never waits for
//  more than the chunk it found going. It reads the metadb only, on a serial queue of its own at utility QoS, with
//  queryMulti, a chunk at a time (64 tracks), and after each chunk sleeps: it asks for as long as the chunk took by the
//  steady clock, its query and its scan, within 1 and 100 ms (paceFor). That's at least as long asleep as in a chunk up
//  to 100 ms, so at most about half its time in chunks by the clock, not by CPU. The sleeps run longer than asked: at
//  4ec0ce1, with 256-track chunks, it was in queries for 27% of its reading time on a first-read pass and 11% on a warm
//  one, with its CPU at 7% and 10% of it. Never activates or changes a playlist.
//
//  The shutdown gate stops it: its worker holds the list and the compiled patterns in a place in the gate, and looks
//  at the gate's flag between chunks, before its pacing sleep, after it and while it pauses. The sleep and the pause's
//  polls wake when the gate closes (ShutdownGate::pauseUnlessClosing), so a quit waits for the rest of the chunk out at
//  most, its query and its scan; before FX4 it could be the rest of the sleep instead, overshoot included, as the
//  flag is looked at before the sleep, not in it. kBackgroundBuilderEnabled is the switch. In an armed probe it's off unless the plan turns it on, so a
//  timing trial or a shot never has it running.
//
//  Main thread, but for what's marked otherwise.
//

#pragma once

#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"

#include <cstddef>
#include <optional>
#include <string>

namespace simplaylist {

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

struct BackgroundBuilderProbeState {
    bool enabled = false;
    bool passOver = false;
    bool reading = false;       // a build is out
    size_t chunksRead = 0;      // of that build, so far: stored as the pacing sleep after a chunk begins
    bool chunkOut = false;      // one of its chunks is being read now, its query first
    size_t built = 0;           // files queued this pass
    size_t skipped = 0;
};
BackgroundBuilderProbeState probeBackgroundBuilderState();

#endif

}  // namespace simplaylist
