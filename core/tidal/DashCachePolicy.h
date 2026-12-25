//
//  DashCachePolicy.h
//
//  Pure helpers for the DASH prefetch blob cache: segment-URL generation
//  and byte-capped LRU eviction. The cache itself owns the concurrency,
//  storage, and downloads.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// Expand a Tidal DASH media template into the ordered segment URL list by
/// substituting $Number$ = 0..count-1. Tidal treats media[$Number$=0] as
/// the init segment, so there is no separate init URL. Returns an empty
/// list when the template lacks $Number$ or count <= 0.
std::vector<std::string> dashSegmentUrls(std::string_view mediaTemplate, std::int64_t count);

struct CachedBlob {
    std::string key;
    std::int64_t bytes = 0;
};

/// Given LRU order (oldest first) and a total byte cap, return the oldest
/// keys to evict so the remaining total fits under the cap. Never evicts the
/// newest (last) entry, so a single blob larger than the cap is still kept.
std::vector<std::string> evictionKeys(const std::vector<CachedBlob>& oldestFirst, std::int64_t capBytes);

JL_COMPONENT_END
