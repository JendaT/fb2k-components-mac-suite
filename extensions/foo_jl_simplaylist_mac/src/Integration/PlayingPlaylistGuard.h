//
//  PlayingPlaylistGuard.h
//  foo_simplaylist_mac
//
//  The playing-playlist guard: points continuation back to the playlist the
//  current track plays from when something else, a library viewer, redirects
//  the playing playlist. One for the host, however many panels exist, including
//  none. The decision is core/simplaylist/PlayingGuardDecision.h. See
//  docs/playing-playlist-guard.md. Moved from PlaylistCallbacks.mm (B5b).
//

#pragma once

namespace simplaylist {

// Registers the guard's playlist callback, once, lets the checks it queues run,
// and starts its 2 s timer, once. Main thread, from
// SimPlaylistCallbackManager::initCallbacks.
void startPlayingPlaylistGuard();

// A check still queued doesn't run, the timer stops and the callback goes. Main
// thread, from SimPlaylistCallbackManager::shutdownCallbacks.
void stopPlayingPlaylistGuard();

}  // namespace simplaylist
