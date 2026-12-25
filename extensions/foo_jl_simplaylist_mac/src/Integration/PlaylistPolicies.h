//
//  PlaylistPolicies.h
//  foo_simplaylist_mac
//
//  The three that watch playlists for the whole host: core/simplaylist/fb2k/FinderOpenPolicy.h, PlayingPlaylistGuard.h and
//  LibrarySelectionSort.h, with what the Mac gives them. Starting one twice is starting it once. Main thread, from
//  SimPlaylistCallbackManager.
//

#pragma once

namespace simplaylist {

void startFinderOpenPolicy();
void stopFinderOpenPolicy();

void startPlayingPlaylistGuard();
void stopPlayingPlaylistGuard();

void startLibrarySelectionSort();
void stopLibrarySelectionSort();
// Re-sorts the library viewer's selection playlist now, if the option is on and the sort is started. Outside playlist
// callbacks (the preferences page).
void sortLibrarySelection();

}  // namespace simplaylist
