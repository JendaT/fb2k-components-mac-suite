//
//  MetadataSeed.cpp
//

#include "tidal/MetadataSeed.h"

#include <set>

JL_COMPONENT_BEGIN(tidal)

void seedTracks(TrackCache &cache, std::span<const Shared<Track>> tracks, std::size_t limit) {
    std::set<std::string_view> listed;
    ListOf<Track> fresh;
    for (const Shared<Track> &track : tracks) {
        if (track->id.empty() || !listed.insert(track->id).second) continue;
        if (!cache.contains(track->id) && fresh.size() < limit) fresh.push_back(track);
    }
    if (fresh.empty()) return;

    std::size_t excess = cache.size() + fresh.size() > limit ? cache.size() + fresh.size() - limit : 0;
    for (auto it = cache.begin(); it != cache.end() && excess > 0;) {
        if (listed.contains(it->first)) {
            ++it;
        } else {
            it = cache.erase(it);
            --excess;
        }
    }
    for (const Shared<Track> &track : fresh) {
        if (cache.size() >= limit) break;
        cache.emplace(track->id, track);
    }
}

void cacheTrack(TrackCache &cache, std::string_view trackId, Shared<Track> track, std::size_t limit) {
    if (cache.size() >= limit) cache.erase(cache.begin(), std::next(cache.begin(), static_cast<std::ptrdiff_t>(cache.size() / 2)));
    if (track) {
        cache.insert_or_assign(std::string(trackId), std::move(track));
    } else if (const auto it = cache.find(trackId); it != cache.end()) {
        cache.erase(it);
    }
}

JL_COMPONENT_END
