//
//  LibrarySelectionSort.h
//  foo_simplaylist_mac
//
//  The library selection sort: with the option on, the library viewer's
//  selection playlist is re-sorted by the user's pattern each time its contents
//  change. One for the host, however many panels exist, including none. Moved
//  from PlaylistCallbacks.mm (B5b).
//

#pragma once

namespace simplaylist {

// Registers the sort's playlist callback, once, and lets the sorts it queues run.
// Main thread, from SimPlaylistCallbackManager::initCallbacks.
void startLibrarySelectionSort();

// A sort still queued doesn't run, and the callback goes. Main thread, from
// SimPlaylistCallbackManager::shutdownCallbacks.
void stopLibrarySelectionSort();

// Re-sort the library viewer's selection playlist now, if the option is on.
// Main thread, outside playlist callbacks (the preferences page).
void sortLibrarySelection();

}  // namespace simplaylist
