//
//  MirrorStatusField.h
//  foo_plorg_mac
//
//  %plorg_mirror_status% title-formatting field and its refresh passes.
//

#pragma once

#include <cstddef>

// Main thread only. Playlist entries (all playlists, duplicates counted) whose
// path lies under the share folder or its link target. Shown in the
// preferences to catch a share folder that matches nothing.
size_t PlorgMirrorCountPlaylistTracksUnderShare();
