//
//  BeatLoop.h
//  foo_wave_seekbar_mac
//
//  The mixer's audio side from the main thread: the "Beat loop" DSP
//  (BeatLoop.cpp) runs LoopEngine first in the playback chain. Loops, jumps
//  and moves go to it as requests and play without a seek; one it turns
//  down (the audio is not buffered, or it has no track time) the view does
//  by seeking, armed so the seek gives it the track time again.
//
//  The playback position foobar2000 reports does not follow what the DSP
//  plays, so the view maps the audio played since the seek (the
//  visualisation clock) through the DSP's timeline instead.
//
//  Main thread only.
//

#pragma once

#include "wave_seekbar/LoopDeck.h"

#include <cmath>
#include <cstdint>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace beatloop {

using Status = LoopStatus;

// Adds the DSP first in the playback chain, or removes it (only when that
// changes the chain)
void setInChain(bool on);
// The DSP is part of the playback running now
bool running();

// A seek of the view's own to `target` is coming: it gives the DSP the
// track time, then `then` (optional) applies. With `playFrom` later than
// `target` (a pre-roll) the DSP holds the audio from `target` as history
// and starts playing at `playFrom` (see LoopArm). Returns the arm's id.
uint64_t armSeek(double target, const LoopAction *then, double playFrom = NAN);
// A request; returns its id. The status says when it was turned down.
uint64_t act(LoopAction action);
// The view's measurement for the DSP's seek `epoch` (see LoopEngine::sync)
void sync(uint64_t epoch, double t0);
Status status();

// Seconds of audio played since the last seek; NAN when not known yet.
// Keeps a visualisation stream open until releaseClock().
double playedSinceSeek();
void releaseClock();

// While the user may change the loop: asks foobar2000 to keep its output
// latency low (foobar2000 2.25 and later), and the DSP sends short steps
// (the decoder then runs ahead about as fast as it plays). Per seekbar
// (`owner`), on while any seekbar's is on and fresher than kFreshSeconds;
// off (also when a seekbar's lapses) lets go of foobar2000's hint once no
// seekbar wants it. A seekbar sends off when it stops its checks or goes.
void setLowLatency(const void *owner, bool on);

// While no change is expected (low latency off) the DSP keeps `seconds` of
// decoded audio ahead, so a forward jump within it plays without a seek; it
// reports them to foobar2000 as its latency. 0: it passes the audio through
// whenever it can. `aheadCap` bounds the decoded audio waiting, the
// reserve's and while hovering alike (INFINITY: no bound); towards a track's
// end it goes down to 0 so the change to the next track happens live. See
// LoopEngine::setReserveSeconds and setAheadCapSeconds.
// A pair older than kFreshSeconds lapses (no reserve, no cap). The last
// seekbar (`owner`) to send one owns it until another sends.
void setReserve(const void *owner, double seconds, double aheadCap);
// No reserve and no cap, at once, but only when `owner` sent the last pair:
// a seekbar going away (or stopping its checks) leaves another's alone, in
// whatever order a host tears one down and builds the next
void clearReserve(const void *owner);

// foobar2000's output buffer is what delays every change. While the mixer
// is on it is set to `mixerMs` (0: left alone); the user's own is kept and
// put back when the mixer goes off (also at the next launch, if foobar2000
// quit in between). Changing it restarts playback once.
void applyMixerBuffer(bool mixerOn, int mixerMs);
// foobar2000's output buffer setting now, ms (0 when unknown)
int outputBufferMs();

// foobar2000 is quitting: lets go of its services while they still exist
// (one still held by a global at exit makes foobar2000 abort) and takes
// none again
void shutdown();

} // namespace beatloop
JL_COMPONENT_END
