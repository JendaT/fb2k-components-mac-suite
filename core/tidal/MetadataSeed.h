//
//  MetadataSeed.h
//
//  Fills the track metadata cache from tracks a list response already carried
//  and from requests for single tracks
//

#pragma once

#include "tidal/Models.h"
#include <map>
#include <span>

JL_COMPONENT_BEGIN(tidal)

using TrackCache = std::map<std::string, Shared<Track>, std::less<>>;  // by track id

inline constexpr std::size_t kTrackCacheLimit = 500;

/// Puts `tracks` into `cache`, which never grows past `limit` entries.
///
/// - A cached entry is never overwritten: it may come from the richer
///   per-track endpoint, and a list entry carries less.
/// - At most the first `limit` tracks not cached yet are taken; tracks without
///   an id are skipped.
/// - When they don't fit, just enough entries that aren't among `tracks` are
///   evicted. Which ones is unspecified. If there aren't enough of those, the
///   last of the new tracks are left out.
void seedTracks(TrackCache &cache, std::span<const Shared<Track>> tracks, std::size_t limit);

/// Stores the answer to a request for one track, over what is there. A full
/// cache loses about half of its entries first; which ones is unspecified.
/// nullptr removes the entry.
void cacheTrack(TrackCache &cache, std::string_view trackId, Shared<Track> track, std::size_t limit);

JL_COMPONENT_END
