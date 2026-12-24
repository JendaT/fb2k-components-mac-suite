//
//  FinderOpenPolicy.h
//  foo_simplaylist_mac
//
//  The Finder-open override: what the preference makes of the host replacing the
//  active playlist when files are opened from Finder. One policy for the host,
//  however many panels exist, including none. The detector is
//  core/simplaylist/FinderOpenDetector.h. Moved from PlaylistCallbacks.mm (B5a).
//

#pragma once

namespace simplaylist {

// Registers the policy's playlist callback, once, and lets the overrides it
// queues run. Main thread, from SimPlaylistCallbackManager::initCallbacks.
void startFinderOpenPolicy();

// An override still queued doesn't run, and the callback goes. Main thread,
// from SimPlaylistCallbackManager::shutdownCallbacks.
void stopFinderOpenPolicy();

}  // namespace simplaylist
