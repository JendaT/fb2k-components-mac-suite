//
//  StreamCache.h
//
//  Thread-safe TTL cache for resolved stream URLs
//

#pragma once

#include "tidal/Models.h"
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// Entries are keyed by track AND requested quality: the same track can sit in
/// a playlist twice with different "?q=" pins, and those resolve to different
/// CDN URLs. A track-only key would serve one pin's stream for the other.
class StreamCache {
public:
    /// nullptr if not cached or expired
    Shared<PlaybackInfo> get(std::string_view trackId, Quality quality, WallTime now);

    /// Store with the default TTL
    void set(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now);

    /// As above, but only if the cache has not been cleared since `epoch` (a
    /// value from currentEpoch() taken when the resolve started). A resolve
    /// still in flight across a sign-in must not put the previous session's
    /// answer back after the clear.
    void set(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now, std::uint64_t epoch);

    /// Bumped by every clear().
    std::uint64_t currentEpoch() const;

    void setWithTtl(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now,
                    std::int64_t seconds);

    /// Remove every cached quality for a track (used when a stream URL expires:
    /// the whole track needs re-resolving, whichever pin asked for it).
    void removeTrack(std::string_view trackId);

    void clear();
    void purgeExpired(WallTime now);
    std::size_t size() const;

    /// Drops the entries; nothing is stored or found from then on.
    void shutdown();

private:
    struct Entry {
        Shared<PlaybackInfo> info;
        WallTime expiry;
    };
    using Key = std::pair<std::string, Quality>;

    void store(std::string_view trackId, Quality quality, Shared<PlaybackInfo> info, WallTime now, std::int64_t seconds,
               std::optional<std::uint64_t> epoch);

    mutable std::mutex mutex_;
    std::map<Key, Entry> entries_;
    std::uint64_t epoch_ = 0;
    bool isShutDown_ = false;
};

JL_COMPONENT_END
