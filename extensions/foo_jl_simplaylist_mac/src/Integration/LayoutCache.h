//
//  LayoutCache.h
//  foo_simplaylist_mac
//
//  The process's layout cache: Core/GroupCacheStore.h on <profile>/simplaylist_layout/, and the
//  once-a-session sweep of what deleted playlists left behind.
//

#pragma once

#include "../Core/GroupCacheStore.h"

namespace simplaylist {

// No metadb epoch yet. S21 brings it, and until then nothing reads a hit's clean.
constexpr uint64_t kNoMetadbEpoch = 0;

// Main thread. Made at first use and never destroyed: a write can outlast on_quit's wait, and
// exit() runs this image's static destructors too.
GroupCacheStore &layoutCacheStore();

// For on_quit, after the gate has closed and the panels have saved. Does nothing if no panel ever
// used the store.
void flushLayoutCacheForQuit();

// Once a session: 30 s from the first call, on main, deletes the anchor rows and layout files of
// playlists that no longer exist. Not sooner, and not at all if the host lists no playlists, so a
// playlist manager still loading can't cost everyone's positions. v1 rows aren't touched.
void scheduleOrphanSweep();

}  // namespace simplaylist
