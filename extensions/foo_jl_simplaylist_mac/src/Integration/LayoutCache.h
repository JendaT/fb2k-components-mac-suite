//
//  LayoutCache.h
//  foo_simplaylist_mac
//
//  The process's layout cache: Core/GroupCacheStore.h on <profile>/simplaylist_layout/, the
//  once-a-session sweep of what deleted playlists left behind, and the art store beside it, on
//  <profile>/simplaylist_layout/art/.
//

#pragma once

#include "../Core/ArtStore.h"
#include "../Core/GroupCacheStore.h"

namespace simplaylist {

// Main thread. Made at first use and never destroyed: a write can outlast on_quit's wait, and
// exit() runs this image's static destructors too.
GroupCacheStore &layoutCacheStore();

// The process's metadb epoch (speed design 8.5, S21). It moves on every on_changed_sorted, whatever tracks
// it names, from a display hook too, and whether or not a panel exists. An entry put at the epoch that's
// current, and not marked since, is clean: every change the host has reported since its tracks were read
// is an item event, which marks it, or a metadb change, which moved this. Starts at 1, so
// kNoMetadbEpoch is never current. Main thread.
uint64_t metadbEpoch();
void advanceMetadbEpoch();

// An item event on the playlist with this number, from inside the host's callback, where the number is
// good: marks what the store holds for it, by GUID at once. Every playlist, the active one too. Nothing
// with no store yet, as an entry read from a file later is never clean. A background build of it stops
// (N1). Main thread.
void markLayoutDirty(size_t playlist);

// Main thread, once, from the art cache, whose lane makes every call on it. Never destroyed, for the
// same reason.
art::ArtStore &artStore();

// For on_quit, after the gate has closed and the panels have saved. Does nothing if no panel ever
// used the store.
void flushLayoutCacheForQuit();

// Once a session: 30 s from the first call, on main, deletes the anchor rows and layout files of
// playlists that no longer exist. Not sooner, and not at all if the host lists no playlists, so a
// playlist manager still loading can't cost everyone's positions. v1 rows aren't touched. The art
// store's own sweep goes along, on its lane.
void scheduleOrphanSweep();

}  // namespace simplaylist
