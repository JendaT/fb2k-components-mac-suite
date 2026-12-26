//
//  LayoutCache.h
//  foo_simplaylist_mac
//
//  The process's layout cache (core/simplaylist/fb2k/ProfileLayouts.h, which says what each of these does), and the art
//  store beside it, on <profile>/simplaylist_layout/art/. Main thread.
//

#pragma once

#include "simplaylist/ArtStore.h"
#include "simplaylist/fb2k/ProfileLayouts.h"
#include "../Core/CoreNames.h"

#include <cstdint>
#include <optional>

namespace simplaylist {

// Never destroyed: a write can outlast on_quit's wait, and exit() runs this image's static destructors too.
ProfileLayouts &profileLayouts();
inline CachedLayouts &layoutCacheStore() { return profileLayouts().store(); }

inline uint64_t metadbEpoch() { return profileLayouts().metadbEpoch(); }
inline void advanceMetadbEpoch() { profileLayouts().advanceMetadbEpoch(); }

class CacheLayoutStore final : public ProfileLayoutStore {
public:
    CacheLayoutStore() : ProfileLayoutStore(profileLayouts()) {}
};

inline void markLayoutDirty(size_t playlist) { profileLayouts().markDirty(playlist); }
inline void markPlaylistItems(size_t playlist) { profileLayouts().markItems(playlist); }
inline uint64_t playlistSetMark(const PlaylistRef &ref) { return profileLayouts().setMark(ref); }
inline std::optional<uint64_t> layoutMarkSequenceIfStore() { return profileLayouts().markSequenceIfStore(); }
inline bool layoutMarkedSince(const PlaylistRef &ref, uint64_t sequence) { return profileLayouts().markedSince(ref, sequence); }
inline void flushLayoutCacheForQuit() { profileLayouts().flushForQuit(); }
inline void scheduleOrphanSweep() { profileLayouts().scheduleSweep(); }

// Once, from the art cache, whose lane makes every call on it. Never destroyed, for the same reason.
art::ArtStore &artStore();

}  // namespace simplaylist
