//
//  StreamCache.cpp
//

#include "tidal/StreamCache.h"

#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

static std::string logName(std::string_view trackId, Quality quality) {
    return std::string(trackId) + "|" + std::string(qualityName(quality));
}

Shared<PlaybackInfo> StreamCache::get(std::string_view trackId, Quality quality, WallTime now) {
    Shared<PlaybackInfo> found;
    {
        const std::lock_guard lock(mutex_);
        const auto it = entries_.find(Key(trackId, quality));
        if (it == entries_.end()) return nullptr;
        if (it->second.expiry <= now) {
            entries_.erase(it);
            return nullptr;
        }
        found = it->second.info;
    }
    logDebug("StreamCache hit: " + logName(trackId, quality));
    return found;
}

void StreamCache::set(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now) {
    store(trackId, quality, std::move(info), now, static_cast<std::int64_t>(kStreamCacheTtl), std::nullopt);
}

void StreamCache::set(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now,
                      std::uint64_t epoch) {
    store(trackId, quality, std::move(info), now, static_cast<std::int64_t>(kStreamCacheTtl), epoch);
}

void StreamCache::setWithTtl(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now,
                             std::int64_t seconds) {
    store(trackId, quality, std::move(info), now, seconds, std::nullopt);
}

void StreamCache::store(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now,
                        std::int64_t seconds, std::optional<std::uint64_t> epoch) {
    if (trackId.empty() || !info) return;
    // Otherwise only a lookup of the same track removes an expired entry, and
    // the cache would grow without bound.
    purgeExpired(now);
    bool isStale = false;
    {
        const std::lock_guard lock(mutex_);
        if (isShutDown_) return;
        isStale = epoch && *epoch != epoch_;
        if (!isStale) entries_[Key(trackId, quality)] = {std::move(info), now + std::chrono::seconds(seconds)};
    }
    if (isStale) {
        logDebug("StreamCache set dropped (cleared since the resolve started): " + std::string(trackId));
    } else {
        logDebug("StreamCache set: " + logName(trackId, quality) + " (TTL: " + std::to_string(seconds) + "s)");
    }
}

void StreamCache::removeTrack(std::string_view trackId) {
    if (trackId.empty()) return;
    {
        const std::lock_guard lock(mutex_);
        if (isShutDown_) return;
        std::erase_if(entries_, [&](const auto &entry) { return entry.first.first == trackId; });
    }
    logDebug("StreamCache remove: " + std::string(trackId) + " (all qualities)");
}

void StreamCache::clear() {
    {
        const std::lock_guard lock(mutex_);
        if (isShutDown_) return;
        ++epoch_;
        entries_.clear();
    }
    logDebug("StreamCache cleared");
}

void StreamCache::purgeExpired(WallTime now) {
    std::size_t purged = 0;
    {
        const std::lock_guard lock(mutex_);
        purged = std::erase_if(entries_, [&](const auto &entry) { return entry.second.expiry <= now; });
    }
    if (purged > 0) logDebug("StreamCache purged " + std::to_string(purged) + " expired entries");
}

std::uint64_t StreamCache::currentEpoch() const {
    const std::lock_guard lock(mutex_);
    return epoch_;
}

std::size_t StreamCache::size() const {
    const std::lock_guard lock(mutex_);
    return entries_.size();
}

void StreamCache::shutdown() {
    // Nothing is logged: the host's settings may be gone already.
    const std::lock_guard lock(mutex_);
    isShutDown_ = true;
    entries_.clear();
}

JL_COMPONENT_END
