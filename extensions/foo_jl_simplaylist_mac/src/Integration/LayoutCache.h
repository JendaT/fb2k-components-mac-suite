//
//  LayoutCache.h
//  foo_simplaylist_mac
//
//  The process's layout cache: Core/GroupCacheStore.h on <profile>/simplaylist_layout/, the
//  once-a-session sweep of what deleted playlists left behind, and the art store beside it, on
//  <profile>/simplaylist_layout/art/.
//

#pragma once

#include "simplaylist/ArtStore.h"
#include "../Core/GroupCacheStore.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/ShowHold.h"
#include "../Core/CoreNames.h"

#include <cstdint>
#include <optional>

namespace simplaylist {

// Main thread. Made at first use and never destroyed: a write can outlast on_quit's wait, and
// exit() runs this image's static destructors too.
GroupCacheStore &layoutCacheStore();

// The process's metadb epoch (speed design 8.5, S21). It moves on every on_changed_sorted, whatever tracks
// it names, from a display hook too, and whether or not a panel exists. An entry put at the epoch that's
// current, with no mark newer than the read its put went by, is clean: every change the host has reported
// since that read is an item event, which marks it with a later sequence (GroupCacheStore::markSequence),
// or a metadb change, which moved this. What the host doesn't report is the gap: docs/DEVLOG.md, S21.
// Starts at 1, so kNoMetadbEpoch is never current. Main thread.
uint64_t metadbEpoch();
void advanceMetadbEpoch();

// The store and the epoch above, as a panel's PlaylistViewportSession asks for them. Stateless: each call goes
// to layoutCacheStore(), which makes the store at first use. Main thread.
class CacheLayoutStore final : public LayoutStore {
public:
    std::optional<GroupCacheStore::Hit> lookup(const PlaylistRef &ref, const std::string &specKey, size_t itemCount,
                                               uint64_t epoch) override;
    std::optional<double> staleAverageGroupSize(const PlaylistRef &ref) override;
    void put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) override;
    void saveIfNeeded(const PlaylistRef &ref) override;
    uint64_t markSequence() override;
    bool markedSince(const PlaylistRef &ref, uint64_t sequence) override;
    uint64_t metadbEpoch() override;
};

// An item event on the playlist with this number, from inside the host's callback, where the number is
// good: marks it in the store, by GUID at once, held or not. Every playlist, the active one too. Nothing
// with no store yet: a panel makes it before it first takes a list, so no put can have read before a mark
// that's lost, and an entry read from a file later is never clean. A background build of it stops (N1).
// Main thread.
void markLayoutDirty(size_t playlist);

// An added, removed or replaced event, from inside the host's callback: markLayoutDirty's mark, and the playlist's set mark
// (core/simplaylist/ShowHold.h's SetMarks, S43), which a reorder or a modified event leaves as it is. The set mark is kept with or
// without a store, and in mode 0 too, so one check after Browsing was off sees what changed then. Main thread.
void markPlaylistItems(size_t playlist);
// The playlist's set mark now; 0 with no such event this session. Main thread.
uint64_t playlistSetMark(const PlaylistRef &ref);

// W18b, for the role band's memo (core/simplaylist/RoleListMemo.h), neither of which makes the store: the store's mark sequence now,
// none while there's no store; and whether ref has been marked after sequence, true ("can't tell") with no store. With no
// store no mark is made (markLayoutDirty), so an entry is only made once marks are kept. Main thread.
std::optional<uint64_t> layoutMarkSequenceIfStore();
bool layoutMarkedSince(const PlaylistRef &ref, uint64_t sequence);

// Main thread, once, from the art cache, whose lane makes every call on it. Never destroyed, for the
// same reason.
art::ArtStore &artStore();

// For on_quit, after the gate has closed and the panels have saved. Does nothing if no panel ever
// used the store.
void flushLayoutCacheForQuit();

// Once a session: 30 s from the first call, on main, deletes the anchor rows and layout files of
// playlists that no longer exist. Not sooner, and not at all if the host lists no playlists, so a
// playlist manager still loading can't cost everyone's positions. v1 anchor rows aren't touched.
// Then every group cache row 1.6.x left (core/simplaylist/SchemaRunner.h, sweepV1GroupCaches), in one
// transaction, whatever playlists the host lists. The art store's own sweep goes along, on its lane.
void scheduleOrphanSweep();

}  // namespace simplaylist
